# New Run desk (issue 4784). Read the base tables without building a ship or changing the run.
extends RefCounted

const Kit := preload("res://ui/theme/orders_kit.gd")

# Short name, keel icon, one perk, fx key, and the figure's shape in the mono face.
# The mask sizes the row without a campaign. Only the sign and unit affect the value.
const TRAITS := {
	"vex": ["Vex", "flank", "Broadsides", "broadPct", "+##%"],
	"malek": ["Hark", "rear", "Rear hits", "rearPct", "+##%"],
	"ashgrove": ["Ashgrove", "wings", "Wing damage", "sqPct", "+##%"],
	"thale": ["Thale", "hull", "Hull & shields", "hpPct", "+##%"],
	"kassar": ["Kassar", "battery", "Battery shots", "battShots", "+#"],
	"vorn": ["Vorn", "focus", "Aim", "aim", "+##"],
	"reyes": ["Reyes", "wings", "Wing damage", "sqPct", "+##%"],
	"maren": ["Maren", "formation", "Line evasion", "lineEv", "+#"],
	"grax": ["Nine-Weld", "move", "Ship speed", "speed", "+#"],
	"sable": ["Sable", "rear", "Rear hits", "rearPct", "+##%"],
	"mott": ["Old Mott", "flame", "Wings ignite", "sqIgnite", "##%"],
	"vesh": ["Vesh", "repair", "Hull per round", "hullRegenPct", "+#%"],
	"matriarch": ["", "swarm", "Spore wings", "sqPct", "+##%"],
	"razormaw": ["Red Wake", "rear", "Rear hits", "rearPct", "+##%"],
	"mending": ["Mending Throng", "repair", "Regrowth", "hullRegen", "+#"],
	"voice": ["The Voice", "bio", "All damage", "dmgPct", "+##%"],
	"aelith": ["Tamsa", "wings", "Carrier wings", "hangar", "+#"],
	"vaelen": ["Saro", "lance", "Lance damage", "lancePct", "+##%"],
	"thorne": ["Vell", "evade", "Evasion", "ev", "+#"],
	"mirelle": ["Brin", "shield", "Shields", "shPct", "+##%"],
	"nekhet": ["Nadir", "repair", "Hull per round", "hullRegenPct", "+#%"],
	"sekhmar": ["Umbra", "lance", "Corona arcs", "lancePct", "+##%"],
	"anuket": ["Ostrel", "rear", "Rear hits", "rearPct", "+##%"],
	"khepra": ["Seveth", "reflect", "Counterfire", "riposte", "##"],
}

const ROW_SIZE := 17
const ICON_SIZE := 20
const GAP := 6
const RANGE_LABEL := "RANGE"
const RANGE_ICON := "range"
const RANGE_LABEL_WIDTH := 92
const RANGE_HOVER := "How far the ship's longest gun reaches, in hexes."
const STRIP_HEXES := 7


static func trait_of(C, id: String) -> Dictionary:
	var admiral: Dictionary = C.ADMIRALS.get(id, {})
	var fx: Dictionary = admiral.get("fx", {})
	var row: Array = TRAITS.get(id, [])
	if row.is_empty() or not fx.has(row[3]):
		var title := str(admiral.get("n", id))
		var doc := str(admiral.get("doc", "")).strip_edges()
		return {"short": title, "icon": "formation", "words": doc if doc != "" else title, "figure": ""}
	var mask: String = row[4]
	var value := float(fx[row[3]])
	var figure := str(roundi(value * 100.0)) + "%" if mask.ends_with("%") else str(roundi(value))
	if mask.begins_with("+") and value >= 0.0:
		figure = "+" + figure
	var short_name: String = row[0]
	if short_name.is_empty():
		short_name = str(admiral.get("n", id)).trim_prefix("The ").get_slice(" of ", 0)
	return {"short": short_name, "icon": row[1], "words": row[2], "figure": figure}


# Measure the words and figure together across every faction. The name sits above them.
static func row_width(font: Font, k: float, with_icon: bool) -> float:
	var size := Kit.px(ROW_SIZE, k)
	var mono := Kit.mono_font()
	var widest := 0.0
	for row: Array in TRAITS.values():
		var words := font.get_string_size(row[2], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var figure := mono.get_string_size(row[4], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		widest = maxf(widest, ceilf(words) + Kit.px(GAP, k) + ceilf(figure))
	return widest + (Kit.px(ICON_SIZE, k) + Kit.px(GAP, k) if with_icon else 0)


static func reach(C, hid: String) -> Dictionary:
	var hull: Dictionary = C.HULLS[hid]
	var guns := []
	var longest := 0
	for mount: Array in hull.w:
		var gun: Dictionary = C.W_[mount[0]]
		if gun.k == "flak": continue
		var distance := int(gun.r)
		guns.append([C.wName(hull.fac, mount[0]), distance])
		longest = maxi(longest, distance)
	return {"max": longest, "guns": guns}


# Physical room per ship. Pass k = 1 for design pixels.
static func strip_mode(room: float, k := 1.0) -> StringName:
	if room >= Kit.px(147, k): return &"numbered"
	if room >= Kit.px(112, k): return &"compact"
	return &"single"


static func reach_hover(C, hid: String) -> String:
	var lines := PackedStringArray()
	for gun: Array in reach(C, hid).guns:
		lines.append("%s %d" % gun)
	if C.map_trial_choice and not lines.is_empty():
		lines.append("Longer on the large map.")
	return "\n".join(lines)


static func prices(C, fac: String) -> String:
	var factors: Dictionary = C.TB.FAC_PRICE.get(fac, {})
	var parts := PackedStringArray()
	for ship_class: String in factors:
		var delta := float(factors[ship_class]) - 1.0
		var change := roundi(absf(delta) * 100.0)
		if change == 0: continue
		var verb := " cost" if parts.is_empty() else ""
		parts.append("%ss%s %d%% %s" % [ship_class, verb, change, "more" if delta > 0.0 else "less"])
	if parts.is_empty(): return ""
	return ", ".join(parts) + (" here." if parts.size() == 1 else ".")
