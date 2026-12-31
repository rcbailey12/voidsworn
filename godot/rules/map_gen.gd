# M1-V2A. The outline and objective determine the fleet pads. Only then may
# landmarks claim cells. Each phase has its own reproducible random stream.
extends RefCounted
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")

const JSM = preload("res://rules/jsm.gd")
const MAP_TRIAL_ENCOUNTERS := ["rout", "ambush", "defend", "hunt", "intercept", "break", "hold", "flagship"]
const MAP_TRIAL_HUNT_GAP := 5
const HUNT_GAP := 9      # columns from the fleet to a Hunt's quarry
const HUNT_SCREEN := 6   # and to the escorts in front of it
const MIN_GAP := 4
const FALLBACK := 7
const BIOMES := ["belt", "station", "planet", "storm", "graveyard"]
const CAPITAL := {"cls": "Dreadnought"}
const CENTER := Vector2i(10, 11)
const STEPS := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1)]


static func _cell(h) -> Vector2i:
	return Vector2i(h.q, h.r)


static func _hex(p: Vector2i) -> Dictionary:
	return {"q": float(p.x), "r": float(p.y)}


static func _offset(c: int, r: int) -> Vector2i:
	return Vector2i(c - floori(r / 2.0), r)


static func _key(R, p: Vector2i) -> String:
	return R.hkey(p.x, p.y)


static func _disk(radius: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for q in range(-radius, radius + 1):
		for r in range(maxi(-radius, -q - radius), mini(radius, -q + radius) + 1):
			cells.append(Vector2i(q, r))
	return cells


static func _stream(seed: int, channel: int):
	var stream := JSM.RandomStream.new()
	stream.rnd_seed((seed ^ (channel * 0x9e3779b9)) & 0xffffffff)
	return stream


static func choose(R, enc: String, cfg: Dictionary) -> Dictionary:
	# R366 keeps both lessons on the open strip, including a split ambush.
	if R.jt(cfg.get("edgeFeature")):
		return {"id": "02", "family": "open", "arena": "strip", "axis": "line"}
	var history: Array = R.RUN.get("mapHistory", [])
	var place = cfg.get("map")
	var pool := []
	for id in R.TB.MAP_ARCHETYPES:
		var a = R.TB.MAP_ARCHETYPES[id]
		if not a.encounters.has(enc): continue
		if id == "12" and (R.RUN.sector < 2 or R.jt(cfg.get("noStar"))): continue
		# The campaign pool keeps its round well. Authored well battles can request a rectangle.
		var arenas = a.arenas
		if id == "12" and place != "planet" and cfg.get("shape") == "deadstar" and cfg.get("arena") in ["strip", "square"]:
			arenas = [cfg.arena]
		for arena in arenas:
			if place == "planet" and (arena == "round" or id == "11"): continue
			if place == "station" and id in ["11", "12"]: continue
			if cfg.get("kind") == "boss" and arena == "strip": continue
			if enc == "break" and arena == "round": continue
			var axis = a.axis
			if enc == "break" and id == "01": axis = "line"
			if enc == "defend" and id == "05": axis = "arc"
			pool.append({"id": id, "family": a.family, "arena": arena, "axis": axis})
	# A requested compact board has short, parallel deployment lines.
	var parallel = cfg.get("map") == "open" and cfg.get("dep") == "line" and cfg.get("arena", "strip") == "strip"
	var small = R.B0small(cfg) and not cfg.has("arena")
	var authored = cfg.get("shape") == "open" and cfg.has("enemies") and (parallel or small)
	if enc == "rout" and (cfg.get("shape") == "compact" or authored):
		return {"id": "02", "family": "open", "arena": "strip", "axis": "line"}
	# Explicit scenario arenas and scripted teaching fields keep their shape.
	var fixed = pool.filter(func(a): return a.arena == cfg.get("arena"))
	if not fixed.is_empty(): pool = fixed
	if cfg.get("map") == "planet" and cfg.get("shape") == "dense":
		var limb = pool.filter(func(a): return a.arena == "square" and a.id != "05")
		if not limb.is_empty(): pool = limb
	if cfg.get("shape") == "deadstar":
		for a in pool:
			if a.id == "12": return a
	if not history.is_empty():
		var fresh = pool.filter(func(a): return a.family != history.back().family)
		if not fresh.is_empty(): pool = fresh
		var unused = pool.filter(func(a):
			return not history.any(func(b): return a.axis == b.axis and a.arena == b.arena))
		if not unused.is_empty(): pool = unused
	return R.pick(pool)


static func _outline(R, m: Dictionary) -> void:
	R.CUT = {}
	R.SOLID = {}
	R._ob.clear()
	var A = R.ARENA
	for r in R.BH:
		for c in R.BW:
			var p := _offset(c, r)
			var x = c if m.mx > 0 else R.BW - 1 - c
			var y = r if m.my > 0 else R.BH - 1 - r
			var out = r < A.mT or r >= R.BH - A.mB or c < A.mL or c >= R.BW - A.mR
			if m.arena == "round":
				out = _cloud_distance(p - CENTER) > int(A.R)
				if m.id == "06" and m.enc != "intercept": out = out or y < 2
			match m.id:
				"04":
					# The convoy crosses on the open side of the bay.
					var limb = 5 - floori(pow((x - m.slide) / 3.0, 2))
					out = out or (y < 3 + limb and (m.enc != "intercept" or absi(c - m.convoy) > 2))
				"05": out = out or x > (24 if m.enc == "defend" else 20) + floori(pow((y - m.mouth) / 2.0, 2))
				"07": out = out or absi((x - 4) - y) > 14
				"09": out = out or x < 1 + maxi(0, 9 - y) or x > 28 - maxi(0, y - 13)
				"11": out = out or (x < 8 and (y < 5 or y > 16))
			if m.shape == "compact":
				out = out or c < 4 + R.CX or c > R.BW - 5 - R.CX or r < 2 + A.mT or r > R.BH - 3 - A.mB
			if out: R.CUT[_key(R, p)] = true


static func _objective(R, m: Dictionary) -> void:
	var mouth := _offset(17 if m.mx > 0 else 12, m.mouth if m.my > 0 else 21 - m.mouth)
	if m.enc == "hold":
		m.relay = _hex(mouth if m.id == "05" else CENTER)
	if m.enc == "defend":
		var site := _offset(6, 11)
		if m.id == "05": site = _offset(21 if m.mx > 0 else 8, mouth.y)
		if m.id == "04": site = _offset(7, 13 if m.my > 0 else 8)
		m.station = _hex(site)
		m.stationR = 2
	elif m.attempt == FALLBACK and m.map == "station":
		# On the last draw reserve the outer corner before forming either
		# fleet. A full line of carriers can otherwise fill every station site.
		var bounds = R.boardBounds()
		m.station = _hex(_offset(bounds.c0 + 2, bounds.r0 + 2))
		m.stationR = 2
	if m.enc == "break": m.exitC = R.boardBounds().c1 - 1
	if m.enc == "intercept": m.exitR = R.boardBounds().r1


static func _station(R, m: Dictionary) -> void:
	for d in _disk(m.stationR):
		R.B.terrain[_key(R, _cell(m.station) + d)] = "station"


static func _finale_fallback(R, cfg: Dictionary, attempt: int) -> bool:
	return attempt == FALLBACK and R.jt(cfg.get("finaleWell")) and not R.jt(cfg.get("edgeFeature"))


static func prepare(R, cfg: Dictionary, enc: String, seed: int, attempt: int) -> Dictionary:
	var combat = R.rng
	R.rng = _stream(seed, 1 + attempt * 3)
	var m := choose(R, enc, cfg)
	var finale_fb: bool = _finale_fallback(R, cfg, attempt)
	if finale_fb:
		m = {"id": "12", "family": R.TB.MAP_ARCHETYPES["12"].family, "arena": "round", "axis": "outward"}
	elif attempt == FALLBACK and not R.jt(cfg.get("edgeFeature")):
		# Rectangular, opposing pads, with all optional cuts removed.
		var id = {"hold": "01", "hunt": "06", "ambush": "08"}.get(enc, "02")
		m = {"id": id, "family": R.TB.MAP_ARCHETYPES[id].family, "arena": "square" if enc == "ambush" else "strip", "axis": "line"}
	m.attempt = attempt
	m.enc = enc
	m.mx = 1 if R.jt(cfg.get("edgeFeature")) or enc in ["break", "hunt"] or R.rnd() < 0.5 else -1
	m.my = 1 if R.rnd() < 0.5 else -1
	m.slide = int(R.ri(10, 19))
	m.mouth = int(R.ri(8, 13))
	m.convoy = 15
	if m.id == "04": m.convoy = 22 if (m.slide < 15) == (m.mx > 0) else 7
	m.bearing = int(R.ri(0, 5))
	m.shift = int(R.ri(-1, 1))
	m.map = "station" if enc == "defend" else cfg.get("map")
	if m.map not in BIOMES:
		m.map = R.pick(R.FAC_MAP[cfg.fac] if R.FAC_MAP.has(cfg.fac) and R.rnd() < 0.55 else BIOMES)
	m.shape = "deadstar" if m.id == "12" else "open"
	if enc == "rout" and cfg.get("shape") == "compact": m.shape = "compact"
	m.line = enc == "rout" and cfg.get("map") == "open" and m.id == "02" and cfg.get("dep") == "line"
	if attempt == FALLBACK:
		m.mx = 1
		m.my = 1
		m.shift = 0
	if finale_fb:
		var wdir: int = floori(_stream(seed, 0).rnd() * 6)
		m.bearing = (wdir + 1) % 6
		m.deadstar = _hex(CENTER + STEPS[wdir] + STEPS[(wdir + 1) % 6])
		m.map = "storm" if cfg.get("map") == "storm" else "graveyard"
		m.finaleFallback = true
	elif m.id == "12":
		var wdir0: int = floori(_stream(seed, 0).rnd() * 6)
		m.deadstar = _hex(CENTER + STEPS[wdir0] + STEPS[(wdir0 + 1) % 6])
	R.ARENA = R.ARENAS[m.arena].duplicate()
	R.ARENA.kind = m.arena
	_outline(R, m)
	_objective(R, m)
	R.rng = combat
	return m


# Each vector is a displacement from the board centre in offset columns and rows.
static func _bearings(m: Dictionary) -> Array:
	var ends = [Vector2i(-9, 0), Vector2i(9, 0)]
	match m.axis:
		"broadside": ends = [Vector2i(0, -7), Vector2i(0, 7)]
		"echelon": ends = [Vector2i(-8, 3), Vector2i(8, -3)]
		"diagonal":
			ends = [Vector2i(-7, -7), Vector2i(7, 7)] if m.id == "07" else [Vector2i(-10, 4), Vector2i(10, -4)]
		"cross": ends = [Vector2i(-7, 0), Vector2i(0, 7)]
		"arc", "pincer", "outward":
			if m.id == "05": return [_offset(15, 11), _offset(6 if m.mx > 0 else 23, 11)]
			var d = m.bearing
			var start = CENTER - STEPS[d] * 7
			if m.axis == "arc": return [start, CENTER + STEPS[d] * 7]
			# Both horns stay on the far side of the star. The outer rim
			# leaves room for the boss escort to turn around its core.
			var radius := 9 if m.axis == "outward" else 8
			return [start, CENTER + STEPS[(d + 1) % 6] * radius, CENTER + STEPS[(d + 5) % 6] * radius]
	var result := []
	for v in ends:
		result.append(_offset(15 + v.x * m.mx, 11 + v.y * m.my + m.shift))
	return result


# Lead ships set the front. Each subsequent ship looks for a free full
# footprint near its place in line, including the bow on its final heading.
static func _separated(u, p: Vector2i, bow: Vector2i, occ: Dictionary) -> bool:
	for h in occ:
		if occ[h].side == u.side: continue
		if mini(_cloud_distance(p - h), _cloud_distance(bow - h)) < MIN_GAP: return false
	return true


static func _formation(R, ships: Array, anchor: Vector2i, target: Vector2i, occ: Dictionary, occupied: Dictionary) -> bool:
	var m = R.B.map
	var facing := _deployFacing(R, _hex(anchor), _hex(target))
	var relay = m.enc == "hold"
	if relay:
		target = _cell(m.relay)
		facing = _deployFacing(R, _hex(anchor), m.relay)
		anchor = target - STEPS[facing] * 6
	var spread = STEPS[(facing + 2) % 6] - STEPS[(facing + 4) % 6]
	var slots = _disk(6)
	slots.sort_custom(func(a, b): return _cloud_distance(a) < _cloud_distance(b))
	for i in ships.size():
		var u = ships[i]
		var row = ceili(i / 2.0) * (1 if i % 2 != 0 else -1)
		var goal = anchor + spread * row
		if m.shape == "compact" or m.line:
			# Stagger the close line so the screen can cover the flagship.
			goal = anchor + spread * row * m.my + STEPS[facing] * int(R.ri(-1, 1))
		if m.axis == "echelon" and m.enc != "break": goal += STEPS[facing] * row
		if m.axis in ["arc", "pincer", "outward"]: goal += STEPS[facing] * absi(row)
		var best := -INF
		var spot
		var f := facing
		for delta in slots:
			var p = anchor + delta
			if occupied.has(p) or not R.onBoard(p.x, p.y): continue
			var dir = facing if relay or m.enc == "break" else _deployFacing(R, _hex(p), _hex(target))
			var bow = p + STEPS[dir] if R._fp2(u) else p
			if relay and mini(_cloud_distance(p - target), _cloud_distance(bow - target)) < 5: continue
			if m.enc == "break" and u.side == "player" and absi(p.y - 11) > 2: continue
			if m.has("station"):
				var gap := 5 if m.enc == "defend" else 7
				if mini(_cloud_distance(p - _cell(m.station)), _cloud_distance(bow - _cell(m.station))) < gap: continue
			if m.id == "12" and mini(_cloud_distance(p - CENTER), _cloud_distance(bow - CENTER)) < 7: continue
			if m.get("finaleFallback") and mini(_cloud_distance(p - _cell(m.deadstar)), _cloud_distance(bow - _cell(m.deadstar))) <= R.WELL_PULL: continue
			if m.enc == "intercept" and R.jt(u.get("transport")):
				if absi(p.x + floori(p.y / 2.0) - m.convoy) > 2 or p.y > R.ARENA.mT + 2: continue
				dir = 1 if p.x + floori(p.y / 2.0) <= m.convoy else 2
			var score = -4 * _cloud_distance(p - goal) - _cloud_distance(delta) + R.rnd()
			if score <= best or not R.footFits(u, p.x, p.y, dir, occ): continue
			if not _separated(u, p, bow, occupied): continue
			best = score
			spot = p
			f = dir
		if spot == null: return false
		u.q = float(spot.x)
		u.r = float(spot.y)
		u.facing = f
		for h in R.footOf(u):
			occ[R.hkey(h.q, h.r)] = u
			occupied[_cell(h)] = u
	return true


static func _ends(R, m: Dictionary) -> Array:
	var ends := _bearings(m)
	if m.line: return [_offset(10, 11 + m.shift), _offset(19, 11 - m.shift)]
	if m.shape == "compact" or R.B.deployMode == "close_line":
		return [_offset(11, 11), _offset(18, 11)]
	match m.enc:
		"hold":
			var goal := _cell(m.relay)
			var d := _deployFacing(R, _hex(ends[0]), m.relay)
			if m.id == "05": d = 1 if m.my > 0 else 4
			return [goal - STEPS[d] * 6, goal + STEPS[d] * 6]
		"defend":
			var west: bool = m.id == "05" and m.mx > 0
			return [_cell(m.station) + STEPS[3 if west else 0] * 6, _offset(6 if west else 23, 11)]
		"intercept":
			if m.id == "04":
				return [_offset(7 if m.convoy > 15 else 22, 12), _offset(m.convoy, 11)]
		"break":
			return [_offset(11, 11), _offset(21, 11 + m.shift), _offset(3, 11)]
		"ambush":
			if ends.size() == 2:
				return [_offset(9, 11), _offset(19, 4), _offset(19, 17)]
	return ends


static func _skill_pad(m: Dictionary, p: Vector2i, origin: Vector2i, taken: Dictionary) -> bool:
	if _cloud_distance(p - origin) > 3: return false
	if m.has("station") and _cloud_distance(p - _cell(m.station)) < (6 if m.enc == "defend" else 8): return false
	if m.enc == "hold" and _cloud_distance(p - _cell(m.relay)) < 6: return false
	if m.id == "12" and _cloud_distance(p - CENTER) < 8: return false
	if m.get("finaleFallback") and _cloud_distance(p - _cell(m.deadstar)) <= 6: return false
	for q in taken:
		if taken[q].side == "enemy" and _cloud_distance(p - q) <= MIN_GAP: return false
	return true


static func place(R) -> bool:
	var m = R.B.map
	var ends := _ends(R, m)
	var players = R.caps("player")
	var enemies = R.caps("enemy").filter(func(u): return not R.jt(u.get("transport")))
	var transports = R.caps("enemy").filter(func(u): return R.jt(u.get("transport")))
	var occ := {}
	var taken := {}
	if m.enc == "intercept":
		if not _formation(R, transports, _offset(m.convoy, R.ARENA.mT + 1), _offset(m.convoy, 20), occ, taken): return false
	if m.enc == "hunt":
		# Issue 4397: the escorts screen the quarry, which waits behind them. A map trial keeps its approved opening, with the
		# quarry in front and the escorts down its escape line.
		var trial: bool = R.RUN.get("mapTrial") == true
		var gap := MAP_TRIAL_HUNT_GAP if trial else HUNT_GAP
		ends = [_offset(8, 11), _offset(20 if trial else 8 + HUNT_SCREEN, 11 + m.shift)]
		JSM.ssort(enemies, Callable(R, "_byCpHp"))
		if enemies.is_empty(): return false
		var quarry = enemies.pop_front()
		if not _formation(R, [quarry], _offset(8 + gap + int(R._fp2(quarry)), 11), ends[0], occ, taken): return false
		if trial: R.B.mapTrialQuarry = quarry
	for fleet in [players, enemies]:
		JSM.ssort(fleet, func(a, b): return b.size - a.size)
	if not _formation(R, players, ends[0], ends[1], occ, taken): return false
	var split := ends.size() == 3
	for i in (2 if split else 1):
		var group := []
		for j in enemies.size():
			var rear: bool = j % 3 == 2 if m.enc == "break" else j % 2 == 1
			if not split or int(rear) == i: group.append(enemies[j])
		if not _formation(R, group, ends[i + 1], ends[0], occ, taken): return false
	if m.id == "12" and not m.get("finaleFallback") and m.get("deadstar") is Dictionary:
		var ds_off: Vector2i = _cell(m.deadstar) - CENTER
		for u in R.alive():
			if _in_pull(R, u, m.deadstar):
				m.deadstar = _hex(CENTER - ds_off)
				break
	if R._deploy_move_skill() != "":
		R.B.skillDeployZone = R.boardHexes().filter(func(h): return _skill_pad(m, _cell(h), ends[0], taken))
	if R.B.has("mapTrialQuarry"):
		for u in enemies: u.mapTrialStart = {"q": u.q, "r": u.r}
	return true


# The saved bearings stay put even if a fleet has since crossed the board.
static func edgeHex(R, side, claimed := {}) -> Variant:
	var origins = R.B.get("map", {}).get("rims", {}).get(side, R.caps(side))
	var occ = R.occMap()
	var best = null
	var score = -INF
	for h in R.boardHexes():
		if occ.has(R.hkey(h.q, h.r)) or R.blocks(R.terr(h.q, h.r)): continue
		var p := _cell(h)
		if claimed.has(p): continue
		for o in origins:
			var delta = _cell(o) - CENTER
			var d = p - CENTER
			var dot = (2 * d.x + d.y) * (2 * delta.x + delta.y) + 3 * d.y * delta.y
			var cross = absi(d.x * delta.y - d.y * delta.x)
			var value = (dot - 5.0 * cross) / maxf(1, _cloud_distance(delta))
			if value > score:
				score = value
				best = h
	return best


static func _reserve(R, m: Dictionary) -> Dictionary:
	var reserved := {}
	var clear = int(R.TB.MAP_ARCHETYPES[m.id].center)
	if m.id == "12": clear = 8
	for d in _disk(clear): reserved[CENTER + d] = true
	for u in R.alive():
		var radius: int = 2
		# When the player is still picking deployment skills, reserve every
		# potential launch too. BattleAPI freezes the hex list at this point.
		if R.B.has("skillTarget"):
			radius = (4 if u.side == "player" else 3) if m.get("finaleFallback") else 5
		for h in R.footOf(u):
			for d in _disk(radius): reserved[_cell(h) + d] = true
	if R.B.has("skillTarget"):
		var zrad: int = 4 if m.get("finaleFallback") else 5
		for h in R.B.get("skillDeployZone", []):
			for d in _disk(zrad): reserved[_cell(h) + d] = true
	if m.has("station"):
		for d in _disk(3): reserved[_cell(m.station) + d] = true
	if m.enc == "hold":
		for d in _disk(2): reserved[_cell(m.relay) + d] = true
		for side in ["player", "enemy"]:
			for u in R.caps(side):
				for h in R.hexLine(u, m.relay): reserved[_cell(h)] = true
	# The Hunter's extra raiders arrive after objective setup. Pick their
	# entry pads against the same occupied board before dressing the rim.
	var hunter = R.B.cfg.get("hunter")
	if hunter is Dictionary:
		var claimed := {}
		for i in R.hunterRaiders(hunter):
			var entry = edgeHex(R, "enemy", claimed)
			if entry == null: break
			claimed[_cell(entry)] = true
			for d in _disk(2): reserved[_cell(entry) + d] = true
	if m.enc == "break" or m.id == "11":
		for c in R.BW:
			for r in range(9, 14): reserved[_offset(c, r)] = true
	if m.enc == "intercept":
		for r in R.BH:
			for c in range(m.convoy - 2, m.convoy + 3): reserved[_offset(c, r)] = true
	return reserved


static func _landmarks(m: Dictionary) -> Array:
	var sites := []
	match m.id:
		"01": sites = [[6, 1], [23, 20], [6, 18], [23, 3]]
		"02": sites = [[3, 5], [26, 16], [8, 16], [21, 5]]
		"03", "10", "12":
			var arc := []
			for i in 4:
				var j = (m.bearing + 1 + floori(i * 2.0 / 3.0)) % 6
				var t = (i * 6) % 9
				arc.append(CENTER + STEPS[j] * (9 - t) + STEPS[(j + 1) % 6] * t)
			return arc
		"04": sites = [[m.slide - 8, 5], [m.slide + 8, 5]]
		"05": sites = [[23, m.mouth - 6], [23, m.mouth + 6]]
		"06": sites = [[7, 5], [12, 16], [18, 5], [23, 16]]
		"07": sites = [[6, 13], [23, 8], [14, 2]]
		"08": sites = [[23, 3], [18, 4], [22, 9]]
		"09": sites = [[10, 5], [19, 16]]
		"11": return []
	var result := []
	for site in sites:
		result.append(_offset(site[0] if m.mx > 0 else 29 - site[0], site[1] if m.my > 0 else 21 - site[1]))
	return result


static func _hole(R, m: Dictionary, kind: String, cells: Array) -> void:
	var points := []
	for p in cells:
		var key := _key(R, p)
		R.CUT[key] = true
		R.SOLID[key] = true
		points.append([p.x, p.y])
	m.holes.append({"kind": kind, "cells": points})
	R._ob.clear()


static func _island(R, m: Dictionary, reserved: Dictionary, site: Vector2i, kind: String, n: int) -> bool:
	var turn = int(R.ri(0, 5))
	var shifts = _disk(4)
	shifts.sort_custom(func(a, b): return _cloud_distance(a) < _cloud_distance(b))
	for shift in shifts:
		var p = site + shift
		var cells := [p]
		for i in range(1, n):
			var step = STEPS[(turn + i - 1) % 6]
			cells.append(p + step)
		if kind == "station": cells = _disk(2).map(func(d): return p + d)
		if kind == "hulk" and n == 4: cells[3] = p - STEPS[turn]
		if cells.any(func(h): return reserved.has(h) or not R.onBoard(h.x, h.y)): continue
		if kind == "station":
			m.station = _hex(p)
			m.stationR = 2
			_station(R, m)
		elif kind == "rock":
			for h in cells: R.B.terrain[_key(R, h)] = "rock"
		else: _hole(R, m, kind, cells)
		for h in cells:
			reserved[h] = true
			for d in STEPS: reserved[h + d] = true
		return true
	return false


static func _dress(R, m: Dictionary, reserved: Dictionary) -> void:
	var T = R.B.terrain
	var lesson = R.jt(R.B.cfg.get("edgeFeature"))
	var promised = R.B.cfg.get("map") in ["planet", "station"]
	if m.attempt == FALLBACK and not promised: return
	if lesson and not promised:
		if m.enc != "defend":
			for c in range(14, 17):
				var p := _offset(c, 4)
				if R.onBoard(p.x, p.y) and not reserved.has(p): T[_key(R, p)] = "rock"
		return
	if m.line: return
	var sites := _landmarks(m)
	if m.shape == "compact": sites = [_offset(15, 6), _offset(15, 15)]
	if m.map == "station" and not m.has("station") and m.id not in ["11", "12"]:
		# Heavy deployments may cover the usual sites. Try each corner before
		# rejecting the layout, including on the open fallback.
		var corners := [_offset(3, 5), _offset(26, 5), _offset(3, 16), _offset(26, 16)]
		for site in [_offset(15, 5), _offset(15, 16), _offset(21, 6), _offset(9, 6)] + sites + [_offset(8, 7), _offset(21, 15)] + corners:
			if _island(R, m, reserved, site, "station", 7): break
	if m.map == "planet" and m.arena != "round" and m.id != "11":
		var top = m.my > 0
		var core = R.offToAx(m.slide if m.mx > 0 else 29 - m.slide, -5 if top else 26)
		var origin = R.hexXZ(core)
		m.planet = {"q": core.q, "r": core.r, "R": 8, "top": top}
		for h in R.boardHexes():
			var p = R.hexXZ(h)
			if JSM.hypot([p.x - origin.x, p.z - origin.z]) <= R.planetEdge(8) + R.HEX_S * 0.45 and not reserved.has(_cell(h)):
				T[R.hkey(h.q, h.r)] = "planet"
				reserved[_cell(h)] = true
	if lesson or m.attempt == FALLBACK: return
	var kinds = ["hulk", "moon", "asteroid", "comet", "rock"]
	var preferred = {"graveyard": "hulk", "planet": "moon", "belt": "rock", "storm": "comet"}
	for i in sites.size():
		var kind = R.pick(kinds)
		if i == 0: kind = preferred.get(m.map, kind)
		if m.id in ["03", "05"]: kind = "moon" if i == 0 or m.id == "05" else R.pick(["moon", "hulk", "comet"])
		var n = int(R.ri(2, 4 if i == 0 else 3)) if kind == "hulk" else (3 if kind == "comet" else int(R.ri(3, 7)))
		_island(R, m, reserved, sites[i], kind, n)


static func _finale_cloud_start(available: Dictionary, well_p: Vector2i) -> Vector2i:
	var start: Vector2i = Vector2i.ZERO
	var best_rim: int = -999
	for p: Vector2i in available:
		var rim_sc: int = _cloud_distance(p - well_p) * 4 + _cloud_distance(p - CENTER)
		if rim_sc > best_rim:
			best_rim = rim_sc
			start = p
	return start


# Sector promises stack with the biome. Reserve and grow each cloud once,
# using a fresh map stream on retries. The open fallback uses the outer rim.
static func _clouds(R, m: Dictionary, reserved: Dictionary) -> bool:
	var wanted := []
	var cond = R.g(R.sectorCond(), "terr")
	if cond != null: wanted.append(cond)
	if m.map == "storm" and not wanted.has("storm"): wanted.append("storm")
	if m.map in ["belt", "graveyard"] and not wanted.has("debris"): wanted.append("debris")
	if m.id == "11" or (wanted.is_empty() and R.rnd() < 0.4):
		if not wanted.has("neb"): wanted.append("neb")
	# R366: the first two battles teach on open ground, so no ion storm there.
	# Drop it last. A lost storm must not make room for a nebula.
	if R.jt(R.B.cfg.get("edgeFeature")): wanted.erase("storm")
	var available := {}
	var finale_fb: bool = bool(m.get("finaleFallback", false))
	for h in R.boardHexes():
		var p := _cell(h)
		if m.attempt == FALLBACK and not finale_fb and absi(p.y - 11) <= 3: continue
		if not reserved.has(p) and R.terr(h.q, h.r) == null: available[p] = _key(R, p)
	for wi: int in range(wanted.size()):
		var kind: String = str(wanted[wi])
		if available.is_empty(): return false
		if finale_fb:
			var n_fb: int = mini(4, maxi(1, available.size() - (wanted.size() - 1 - wi)))
			for p: Vector2i in _grow_cloud(R, available, _finale_cloud_start(available, _cell(m.deadstar)), n_fb):
				R.B.terrain[available[p]] = kind
				available.erase(p)
			continue
		var col := int(R.ri(6, 23))
		var u: float = R.rnd()
		var row := 3 if u < 0.5 else 18
		if kind == "storm" and m.arena == "square" and m.attempt < FALLBACK:
			# Reuse the roll within each half so the flank choice costs no extra draw.
			var z := fposmod(2.0 * u, 1.0)
			if z < 0.65:
				var j := floori(4.0 * z / 0.65)
				row = 5 + j if u < 0.5 else 16 - j
				if m.enc == "hold":
					var relay_col := int(m.relay.q) + floori(m.relay.r / 2.0)
					col = clampi(relay_col + (-3 if col < 15 else 3), 0, R.BW - 1)
		var seed := _offset(col, row)
		if m.id == "11": seed = _offset(m.slide, 3 if m.my > 0 else 18)
		var closest := INF
		var start
		for p in available:
			var dist := _cloud_distance(p - seed)
			if dist < closest:
				start = p
				closest = dist
		var n = int(R.ri(16, 22)) if m.attempt < FALLBACK else 4
		for p in _grow_cloud(R, available, start, n):
			R.B.terrain[available[p]] = kind
			available.erase(p)
	return true


# Independent terrain samples used by the cloud renderer and benchmarks.
static func genTerrain(R, map, shape, opt) -> Dictionary:
	R.CUT = {}
	R.SOLID = {}
	R._ob.clear()
	var T := {}
	var cond = R.g(opt.get("cond"), "terr") if opt != null else null
	R.TERRAIN_META = {"map": map, "shape": shape}
	for kind in ["neb", "storm"]:
		if cond == kind or map == ("belt" if kind == "neb" else "storm"):
			var inset = 7 if cond == kind else 5
			_cloud_blob(R, T, kind, int(R.ri(16, 22)), inset, R.BW - inset - 1, 1, R.BH - 2)
	return T


# Radius two erosion leaves a five-cell fairway around every stern.
# This stronger condition means every intermediate heading fits, so we
# can find disjoint centre lines first and replay the exact turns afterward.
static func _fairways(R) -> Dictionary:
	var open := {}
	for h in R.boardHexes():
		var t = R.terr(h.q, h.r)
		if not R.blocks(t) and t != "storm": open[_cell(h)] = true
	var result := {}
	var offsets := _disk(2)
	for p in open:
		var wide := true
		for d in offsets:
			if not open.has(p + d):
				wide = false
				break
		if wide: result[p] = true
	return result


static func _route(grid: Dictionary, start: Vector2i, goal: Vector2i) -> Array:
	var queue := [start]
	var prev := {start: start}
	var index := 0
	while index < queue.size():
		var p = queue[index]
		index += 1
		if p == goal:
			var path := [p]
			while p != start:
				p = prev[p]
				path.push_front(p)
			return path
		for d in STEPS:
			var n = p + d
			if grid.has(n) and not prev.has(n):
				prev[n] = p
				queue.append(n)
	return []


static func _sail(R, path: Array, f: int) -> bool:
	if path.size() < 4: return false
	var occ := {} # A permanent passage ignores ships that can move away.
	for i in range(path.size() - 1):
		var p = path[i]
		var next = path[i + 1]
		var dir := STEPS.find(next - p)
		while f != dir:
			f = (f + (1 if posmod(dir - f, 6) <= 3 else 5)) % 6
			if not R.footFits(CAPITAL, p.x, p.y, f, occ): return false
		if not R.footFits(CAPITAL, next.x, next.y, f, occ): return false
	return true


static func capital_routes(R) -> bool:
	var grid := _fairways(R)
	var ends := []
	var facing := 0
	for side in ["player", "enemy"]:
		var best := INF
		var pad
		for u in R.caps(side):
			if R.jt(u.get("transport")): continue
			for p in grid:
				var distance := _cloud_distance(p - _cell(u))
				if distance < best:
					pad = p
					best = distance
					if side == "player": facing = int(u.facing)
			if best == 0: break
		if best > 2: return false
		ends.append(pad)
	var path := _route(grid, ends[0], ends[1])
	if not _sail(R, path, facing): return false
	# The second route may share the staging and destination cells only.
	for p in path.slice(1, -1): grid.erase(p)
	return _sail(R, _route(grid, ends[0], ends[1]), facing)


# A front ship pointed directly at the relay attains the hex-distance
# lower bound using only 1 MP forward steps. Either footprint counts.
static func relay_cost(R, side: String, moving = null, pad = null) -> int:
	var goal := _cell(R.B.map.relay)
	var cost := 999
	for u in R.caps(side):
		var p := _cell(pad if is_same(u, moving) else u)
		var d = STEPS[int(u.facing)]
		for mp in 12:
			if not R.footFits(u, p.x, p.y, u.facing, {}): break
			if _cloud_distance(goal - p) <= 1 or (R._fp2(u) and _cloud_distance(goal - p - d) <= 1):
				cost = mini(cost, mp)
				break
			p += d
	return cost


static func _clear(R, p: Vector2i) -> bool:
	return R.onBoard(p.x, p.y) and R.terr(p.x, p.y) == null


# Every declared cell must be part of one compact, connected solid.
# A disconnected shard or an unlabelled cut cannot borrow another piece's art.
static func _valid_landmarks(R) -> bool:
	var seen := {}
	var large_wreck := false
	for hole in R.B.map.holes:
		var n = hole.cells.size()
		if n < 1 or n > {"deadstar": 19, "comet": 3, "hulk": 4}.get(hole.kind, 7): return false
		if hole.kind == "hulk":
			if n < 2 or (n == 4 and large_wreck): return false
			if n == 4: large_wreck = true
		var cells := {}
		for qr in hole.cells:
			var key = R.hkey(qr[0], qr[1])
			if seen.has(key) or not R.SOLID.has(key) or R.onBoard(qr[0], qr[1]): return false
			seen[key] = true
			cells[Vector2i(qr[0], qr[1])] = true
		var stack := [cells.keys()[0]]
		while not stack.is_empty():
			var p = stack.pop_back()
			if not cells.erase(p): continue
			for d in STEPS:
				if cells.has(p + d): stack.append(p + d)
		if not cells.is_empty(): return false
	return seen.size() == R.SOLID.size()


static func separated(R) -> bool:
	var enemy := []
	for u in R.caps("enemy"):
		for h in R.footOf(u): enemy.append(_cell(h))
	for u in R.caps("player"):
		for h in R.footOf(u):
			for p in enemy:
				if _cloud_distance(p - _cell(h)) < MIN_GAP: return false
	return true


# The first gravity tick runs before control passes to the player. Wings ignore it.
static func _in_pull(R, u: Dictionary, well: Dictionary) -> bool:
	return not R.jt(u.get("isSq")) and R.hdist(u, well) <= R.WELL_PULL


static func validate(R) -> bool:
	var m = R.B.map
	if not R.jt(R.B.cfg.get("finaleWell")):
		if R.B.cfg.get("map") == "station" and not m.has("station"): return false
		if R.B.cfg.get("map") == "planet" and m.enc != "defend" and not m.has("planet"): return false
	if R.B.spawnCleared != 0 or not separated(R) or not _valid_landmarks(R): return false
	var ring := _disk(2)
	var occ = R.occMap()
	for u in R.alive():
		if not R.footFits(u, u.q, u.r, u.facing, occ): return false
		if m.id == "12" and _in_pull(R, u, m.deadstar): return false
		for h in R.footOf(u):
			for d in ring:
				var p = _cell(h) + d
				if R.SOLID.has(_key(R, p)) or R.terr(p.x, p.y) != null: return false
	var radius = int(R.TB.MAP_ARCHETYPES[m.id].center)
	if m.id == "12": radius = 8
	for d in _disk(radius):
		var p := CENTER + d
		if m.id == "12":
			if _cloud_distance(p - _cell(m.deadstar)) <= 2:
				if not R.SOLID.has(_key(R, p)): return false
				continue
			# The strip's last row is seven steps below CENTER.
			if p.y >= R.BH - R.ARENA.mB: continue
		if not _clear(R, p): return false
	match m.enc:
		"hold":
			for d in ring:
				if not _clear(R, _cell(m.relay) + d): return false
			var a := relay_cost(R, "player")
			var b := relay_cost(R, "enemy")
			if maxi(a, b) == 999 or absi(a - b) > 1: return false
		"defend":
			for d in _disk(3):
				var p = _cell(m.station) + d
				if _cloud_distance(d) == 3:
					if not _clear(R, p): return false
				elif not R.onBoard(p.x, p.y) or R.terr(p.x, p.y) != "station": return false
		"break":
			for c in range(int(m.exitC), int(m.exitC) + 2):
				for r in range(9, 14):
					if not _clear(R, _offset(c, r)): return false
		"intercept":
			for r in range(R.ARENA.mT, int(m.exitR) + 1):
				for c in range(m.convoy - 2, m.convoy + 3):
					if not _clear(R, _offset(c, r)): return false
	return capital_routes(R)


static func finish(R) -> bool:
	var m = R.B.map
	m.rims = {}
	for side in ["player", "enemy"]:
		m.rims[side] = R.caps(side).filter(func(u): return not R.jt(u.get("transport"))).map(func(u): return _hex(_cell(u)))
	var pads := _reserve(R, m)
	var combat = R.rng
	R.rng = _stream(R.B.seed, 3 + m.attempt * 3)
	m.holes = []
	R.B.spawnCleared = 0
	if m.has("station"): _station(R, m)
	if m.id == "12":
		# Keep the well independent of layout retries and fleet size. Channel zero
		# belongs to the battle seed, before the three streams per layout.
		var direction := floori(_stream(R.B.seed, 0).rnd() * 6)
		var lateral: Vector2i = STEPS[direction] + STEPS[(direction + 1) % 6]
		var ds_hex: Variant = m.get("deadstar")
		var well_hex: Dictionary = ds_hex if (ds_hex is Dictionary and (ds_hex as Dictionary).has("q") and (ds_hex as Dictionary).has("r")) else _hex(CENTER + lateral)
		if well_hex == _hex(CENTER + lateral):
			# A narrow strip can fold a deployment wing toward the well. Try the
			# opposite side before rejecting the layout in validate().
			for u in R.alive():
				if _in_pull(R, u, well_hex):
					well_hex = _hex(CENTER - lateral)
					break
		m.deadstar = well_hex
		R.B.well = m.deadstar
		var well := _cell(m.deadstar)
		_hole(R, m, "deadstar", _disk(2).map(func(d): return well + d))
	_dress(R, m, pads)
	var valid := _clouds(R, m, pads) and validate(R)
	R.rng = combat
	if not valid: return false
	if R.B.has("mapTrialQuarry"):
		var aim := _offset(R.boardBounds().c1, R.boardBounds().r0)
		var open = R.boardHexes().filter(func(h): return not R.blocks(R.terr(h.q, h.r)))
		open.sort_custom(func(a, b): return _cloud_distance(_cell(a) - aim) < _cloud_distance(_cell(b) - aim))
		R.B.mapTrialBearing = open[0]
	var history: Array = R.RUN.get("mapHistory", [])
	history.append({"arena": m.arena, "axis": m.axis, "family": m.family})
	R.RUN.mapHistory = history.slice(-3)
	return true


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


static func _deployFacing(R, h, target) -> int:   # the facing deploy gives a ship at h with no fixed facing (toward the board centre)
	var x = R.SQRT3 * ((target.q - h.q) + (target.r - h.r) / 2.0); var y = 1.5 * (target.r - h.r)
	return int(fmod(fmod(JSM.jsround(JSM.atan2(y, x) * 180.0 / PI / 60.0), 6.0) + 6.0, 6.0))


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
