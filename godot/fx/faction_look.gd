extends RefCounted
# Per-faction look as data (G4): every faction colour and style that effects, hull materials and backdrops use comes
# from res://fx/faction_looks.json, so a faction's palette can change in one file (lore round 3: the Deathless will likely
# go dark violet-black with a white-gold corona, the Ithar clear crystal with rainbow edges; nothing is repainted until
# Ryan signs off, but the swap is then a data edit).
#
# Fields (linear RGB triples; null where a faction has none):
#   weapon, shield, engine     effect colours (shield null: no shield bubble)
#   shield_style               0 veil, 1 hex lattice, 2 patchy, 3 prismatic
#   trail                      0 clean, 1 sooty sputter, 2 spore puffs, 3 guttering
#   shielded                   default for fx.add_ship's info.shielded
#   engine_extra               "none", "soot" (Corsair coughs), "spores" (Chorus), "embers" (Deathless)
#   damage_glow                fire and lit conduits inside hull damage
#   hull_fix                   [rim amount, rim tint, albedo lift] for look.gd's hull fix (dark hulls)
#   nebula                     three colours for the battle sky when this faction is the enemy (world.gd)
#   accent                     a second effect colour; when set, a corona round each engine core (four factions set one)
#   shield_edge                an edge colour or "rainbow" for the shield bubble's rim (none in use yet)
#   rift_shape                 contour family for the shared warp, pulse and launch kit
# R590: the file keeps the old faction ids (stems): Blender kits, bakes and the look bench read and hash it. Callers pass game
# ids (or stems); of() and has() look them up through FactionIds.stem(). Display names live in the story tables, not here.

const FactionIds = preload("res://rules/faction_ids.gd")
const PATH := "res://fx/faction_looks.json"
const FALLBACK := "voidsworn"   # a stem, like every key in the file

static var _cache: Dictionary = {}
static var _warned_factions := {}
static var _cache_lock := Mutex.new()


static func _col(v) -> Variant:
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return v


static func table() -> Dictionary:
	_cache_lock.lock()
	if not _cache.is_empty():
		var ready := _cache
		_cache_lock.unlock()
		return ready
	var f := FileAccess.open(PATH, FileAccess.READ)
	var raw: Variant = JSON.parse_string(f.get_as_text()) if not is_same(f, null) else null
	if not (raw is Dictionary):
		push_error("faction_look: cannot read " + PATH)
		raw = {}
	var parsed := {}
	for id in raw:
		if String(id).begins_with("_"):
			continue
		var src: Dictionary = raw[id]
		var d := {}
		for k in src:
			var v = src[k]
			if k == "nebula" and v is Array:
				var neb: Array = []
				for c in v:
					neb.append(Vector3(float(c[0]), float(c[1]), float(c[2])))
				d[k] = neb
			elif k in ["shield_style", "trail"]:
				d[k] = int(v)
			elif k == "hull_fix":
				d[k] = [float(v[0]), float(v[1]), float(v[2])]
			else:
				d[k] = _col(v)
		parsed[String(id)] = d
	_cache = parsed
	_cache_lock.unlock()
	return parsed


static func of(faction: String) -> Dictionary:
	var t := table()
	var id := FactionIds.stem(faction.to_lower())
	if t.has(id):
		return t[id]
	var warn := false
	_cache_lock.lock()
	if not _warned_factions.has(id):
		_warned_factions[id] = true
		warn = true
	_cache_lock.unlock()
	if warn:
		push_warning("FX faction '%s' is unknown. Using '%s'." % [id, FALLBACK])
	return t.get(FALLBACK, {})


# Drop the cache (a look editor or a test that rewrites the json).
static func reload() -> void:
	_cache_lock.lock()
	_cache = {}
	_cache_lock.unlock()


# Issue 1205 (R333): the one source for faction effect colours outside fx/. hull_table's old FAC3D table (windows,
# engines, bolts, beams, shields) is gone; battle fallbacks, ShipView's guessed engine glows and the test benches read here.
static func has(faction: String) -> bool:
	return table().has(FactionIds.stem(faction.to_lower()))


static func _pick(faction: String, key: String, alt: String) -> Color:
	var d := of(faction)
	var v = d.get(key)
	if not (v is Color):
		v = d.get(alt)
	return v if v is Color else Color(1, 1, 1)


static func engine(faction: String) -> Color:
	return _pick(faction, "engine", "weapon")


static func weapon(faction: String) -> Color:
	return _pick(faction, "weapon", "engine")


static func hull_finish(faction: String) -> Dictionary:
	return of(faction)["hull_finish"]


# A faction with no shield bubble (shield null) still gets a hit flash: its weapon colour.
static func shield(faction: String) -> Color:
	return _pick(faction, "shield", "weapon")

# Death spark colours are stored beside the rest of the death look as linear RGB.
static func death_spark(faction: String) -> Color:
	var look := of(faction)
	var tint = _col(look.get("death", {}).get("spark"))
	return tint if tint is Color else look["damage_glow"]

# The same hue lights the wound and the shared hit/death core. Hotter exposure
# moves toward white, rather than looking up a second death palette.
static func core(faction: String) -> Color:
	return _pick(faction, "damage_glow", "damage_glow")


static func scorch(faction: String) -> Color:
	return scorch_for(of(faction))


static func scorch_for(look: Dictionary) -> Color:
	return _col(look["wound"]["scorch_col"])


static func smoke(faction: String) -> float:
	return float(of(faction).get("death", {}).get("smoke", table()[FALLBACK]["death"]["smoke"]))


static func ichor(faction: String) -> Color:
	return _col(of(faction)["interior"]["roles"]["ichor"])
