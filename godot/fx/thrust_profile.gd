extends RefCounted
const FLOOK := preload("res://fx/faction_look.gd")
# Issue 1582 item 5: six faction movement personalities. One table, read by ShipView for its manoeuvring jets and its
# ignition beat. Colours come from fx/faction_looks.json (the one faction colour file, R367) where a jet takes the drive's
# colour; the jet tints here are the gas or light a faction's jets give off, not new faction colours.
# Stage 1's rules hold for all six: turn, then burn, then turn; no skating; no roll on warships (RULEBOOK 7.1 to 7.5).
# Every number is a tuning value chosen by eye at camera 170 (RULEBOOK 7.7).
#
# style:  gas     a compressed-gas puff that leaves the nozzle and spreads (Sunward, Directorate, Hullbreakers)
#         glint   a short prismatic flash that stays on the hull's vanes, hue walking along the spectrum (Glasswrights)
#         pulse   a soft bioluminescent swell at the vent that breathes out and fades, no jet of gas (Chorus)
#         ripple  a cold violet ring that opens out from the drive ring and fades, no flame or gas (Eclipse)
# ign:    the ignition beat against Stage 1's (spool-up lag before the hull breaks inertia)
# cool_s: seconds the drive light takes to fade after thrust stops
# size:   jet size against Stage 1's; life: how long it lasts against Stage 1's; spread: how far a puff spreads
# speed:  how fast the gas leaves the nozzle against Stage 1's
# sparks: legacy field kept at zero for all authored jets
# jitter: how rough the puffs are (size and timing scatter)
# drive_pulse: a slow glow swell on the main drive while it burns (Sunward radiators)

const DEFAULT := {"style": "gas", "tint": Color(0.85, 0.88, 0.95), "ign": 1.0, "cool_s": 0.40, "size": 1.0, "life": 1.0, "spread": 5.0,
	"speed": 1.0, "sparks": 0, "jitter": 0.0, "drive_pulse": 0.0}

# Fire uses lean, settle and overshoot. Move uses fractions of length, a time multiplier and degrees of yaw.
const POSE := {
	"sunward": {"lean": 1.15, "settle": 1.25, "overshoot": 0.10, "gather": 0.025, "carry": 0.024, "move_settle": 1.15, "yaw": 1.05},
	"meridian": {"lean": 0.80, "settle": 0.80, "overshoot": 0.0, "gather": 0.020, "carry": 0.021, "move_settle": 0.88, "yaw": 0.72},
	"hullbreakers": {"lean": 1.25, "settle": 0.90, "overshoot": 0.25, "gather": 0.024, "carry": 0.025, "move_settle": 0.96, "yaw": 1.20},
	"glasswrights": {"lean": 0.85, "settle": 1.20, "overshoot": 0.0, "gather": 0.021, "carry": 0.023, "move_settle": 1.08, "yaw": 0.84},
	"chorus": {"lean": 1.15, "settle": 1.15, "overshoot": 0.15, "gather": 0.023, "carry": 0.024, "move_settle": 1.04, "yaw": 0.96},
	"eclipse": {"lean": 0.70, "settle": 0.60, "overshoot": 0.0, "gather": 0.019, "carry": 0.020, "move_settle": 0.80, "yaw": 0.60},
}

const TABLE := {
	# Sunward Crusade: heavy industrial inertia, clear spool-up lag, compact twin-bore compressed-gas puffs, radiator pulse
	"sunward": {"style": "gas", "tint": Color(0.96, 0.92, 0.86), "ign": 1.6, "cool_s": 0.50, "size": 0.72, "life": 0.72, "spread": 3.4,
		"speed": 1.15, "drive_pulse": 0.18},
	# Meridian Directorate: crisp blue-white, computer-timed, tidy and short; no wasted rattle
	"meridian": {"style": "gas", "tint": Color(0.78, 0.9, 1.0), "ign": 0.75, "cool_s": 0.37, "size": 0.85, "life": 0.95, "spread": 3.0,
		"speed": 1.25},
	# Ashfall Hullbreakers: a hot amber overburn kick off the line, rough punchy counter-blasts
	"hullbreakers": {"style": "gas", "tint": Color(1.0, 0.62, 0.32), "ign": 0.6, "cool_s": 0.45, "size": 1.25, "life": 0.9, "spread": 7.0,
		"speed": 1.35, "sparks": 0, "jitter": 0.35},
	# The Glasswrights: hardly any gas; a prismatic light shimmer along the vanes as the hull trims
	"glasswrights": {"style": "glint", "tint": Color(1.0, 0.86, 0.53), "ign": 0.9, "cool_s": 0.40, "size": 0.9, "life": 1.4, "spread": 0.0,
		"speed": 0.0},
	# The Chorus: bioluminescent vent surges with an organic pulse cadence instead of mechanical jets
	"chorus": {"style": "pulse", "tint": Color(0.72, 0.95, 0.3), "ign": 1.2, "cool_s": 0.48, "size": 1.3, "life": 2.2, "spread": 1.6,
		"speed": 0.15},
	# Eclipse: cold violet-black null ripples round the drive rings, no flame or gas; silent, dead-level precision
	"eclipse": {"style": "ripple", "tint": Color(0.57, 0.38, 0.96), "ign": 0.5, "cool_s": 0.35, "size": 1.3, "life": 2.0, "spread": 3.2,
		"speed": 0.0},
}


static func of(faction: String) -> Dictionary:
	var p: Dictionary = DEFAULT.duplicate()
	p.merge(TABLE.get(faction, {}), true)
	return p


# Issue 2042: faction-tinted RCS cone-jet palette from fx/faction_looks.json (never hardcoded per-ship overrides).
# Returns {"core": Color, "wash": Color, "kind": int, "style": String}.
# kind: 0 directional cone jet (gas), 1 Glasswright prismatic vane flare, 2 Chorus organic pulse, 3 Eclipse null ripple.
static func palette(faction: String) -> Dictionary:
	var fid := faction.to_lower()
	var profile := of(fid)
	var style := str(profile.get("style", "gas"))
	var info := FLOOK.of(fid)
	var eng: Color = FLOOK.engine(fid)
	var acc = info.get("accent")
	match style:
		"glint":
			# Glasswrights: pale crystal core + pearl-silver stored-light edge (issue 3904), no white cold gas.
			return {"core": FLOOK.weapon(fid), "wash": eng, "kind": 1, "style": style}
		"pulse":
			# Chorus: organic bioluminescent vent pulse from faction_looks.json.
			var dmg: Color = info.get("damage_glow", eng) if info.get("damage_glow") is Color else eng
			return {"core": dmg.lerp(Color(0.92, 1.0, 0.68), 0.25), "wash": eng, "kind": 2, "style": style}
		"ripple":
			# Eclipse: cold violet null ripple, strictly violet (no green, no orange).
			var wc: Color = info.get("weapon_core", eng) if info.get("weapon_core") is Color else eng
			return {"core": eng.lerp(Color(0.92, 0.86, 1.0), 0.3), "wash": wc, "kind": 3, "style": style}
		_:
			# Mechanical gas factions: hot core + faction-tinted conical wash from faction_looks.json.
			var core: Color = eng.lerp(Color.WHITE, 0.62)
			var wash: Color = eng.lerp(Color.WHITE, 0.28)
			if fid == "sunward" and acc is Color:
				# Issue 3140: Sunward twin-bore RCS uses a brief cream-white throat kick + dissipating warm industrial steam.
				core = eng.lerp(Color(1.0, 0.95, 0.86), 0.78)
				wash = (acc as Color).lerp(Color(0.84, 0.76, 0.66), 0.65)
			elif fid == "hullbreakers" and acc is Color:
				core = eng.lerp(Color(1.0, 0.92, 0.78), 0.5)
				wash = eng.lerp(acc as Color, 0.25)
			return {"core": core, "wash": wash, "kind": 0, "style": style}


# Issue 4154: the drive's colour down its length, hottest at the bell: four stops, each [colour, where along the burn].
# Sunward banked forge, Meridian ion, Hullbreaker dirty fuel, Chorus bioluminescence, Glasswright stored light, and Eclipse
# violet only (R372). `style` picks the burn's behaviour in SH.RIBBON, in the same order as throat_palette.
const DRIVE_RAMP := {
	"sunward": {"style": 0, "stops": [[Color(1.0, 0.95, 0.78), 0.0], [Color(1.0, 0.30, 0.04), 0.20],
		[Color(0.66, 0.13, 0.025), 0.66], [Color(0.14, 0.035, 0.015), 0.96]]},
	"meridian": {"style": 1, "stops": [[Color(0.92, 0.98, 1.0), 0.0], [Color(0.34, 0.74, 1.0), 0.22],
		[Color(0.09, 0.32, 0.86), 0.62], [Color(0.02, 0.06, 0.24), 1.0]]},
	"hullbreakers": {"style": 2, "stops": [[Color(1.0, 0.86, 0.50), 0.0], [Color(1.0, 0.38, 0.05), 0.16],
		[Color(0.52, 0.11, 0.02), 0.52], [Color(0.09, 0.055, 0.04), 0.90]]},
	"chorus": {"style": 3, "stops": [[Color(0.95, 1.0, 0.62), 0.0], [Color(0.72, 0.84, 0.16), 0.24],
		[Color(0.28, 0.44, 0.07), 0.64], [Color(0.07, 0.10, 0.02), 1.0]]},
	"glasswrights": {"style": 4, "stops": [[Color(1.0, 0.98, 0.95), 0.0], [Color(0.80, 0.86, 0.94), 0.26],
		[Color(0.48, 0.55, 0.70), 0.66], [Color(0.16, 0.17, 0.28), 1.0]]},
	"eclipse": {"style": 5, "stops": [[Color(0.90, 0.82, 1.0), 0.0], [Color(0.58, 0.34, 0.98), 0.20],
		[Color(0.30, 0.10, 0.72), 0.62], [Color(0.07, 0.02, 0.22), 1.0]]},
}
const ENGINE_ATLASES := "res://fx/atlases/engines/"
const SHARED_BURN := "lw_drive_plume"   # the rocket and ion fleets
const OWN_FIELDS := ["glasswrights", "chorus", "eclipse"]   # no metal bell: a burn and a thruster burst each, in RCS kind order


static func drive_ramp(faction: String) -> Dictionary:
	return DRIVE_RAMP.get(faction.to_lower(), DRIVE_RAMP["sunward"])


# The ramp as SH.RIBBON reads it: rgb and the stop's place along the burn.
static func drive_stops(faction: String) -> PackedVector4Array:
	var out := PackedVector4Array()
	for stop: Array in drive_ramp(faction)["stops"]:
		var c: Color = stop[0]
		out.append(Vector4(c.r, c.g, c.b, stop[1]))
	return out


# The authored burn and thruster burst a faction plays. A gas thruster keeps the shared vent flipbook: rcs_fields is "".
static func drive_fields(faction: String) -> String:
	var asset := SHARED_BURN + ("_" + faction if faction in OWN_FIELDS else "")
	return ENGINE_ATLASES + asset + "/" + asset + "_fields.png"


static func rcs_fields(faction: String) -> String:
	if faction not in OWN_FIELDS:
		return ""
	return ENGINE_ATLASES + "lw_rcs_" + faction + "/lw_rcs_" + faction + "_fields.png"


# Path -> atlas bucket, for the battle's loading cover.
static func warm_paths_for(factions: Array) -> Dictionary:
	var out := {}
	for f in factions:
		if str(f) in OWN_FIELDS:
			out[drive_fields(str(f))] = str(f)
			out[rcs_fields(str(f))] = str(f)
	return out


# Issue 3140: per-faction recessed engine interior throat palette and style shared by FXShip (SH.SPRITE throat_mode)
# and ShipView (recessed hp_eng Sprite3D nozzle_glows on campaign/fallback paths).
# style: 0 Sunward coal-bed furnace, 1 Meridian slotted naval blue-white, 2 Hullbreaker overburn soot-rimmed bell,
#        3 Chorus bio-vessel peristaltic organ vent (metal=0.0), 4 Glasswright faceted kiln-focus optic,
#        5 Eclipse dark monolithic shade + strictly violet-only corona ring (R372: never orange, never green).
# parked_far (issue 4154): a parked throat seen from the battle camera: its smallest size in pixels at 1080 lines and its
# light gain. The Hullbreakers get the most: their sooty bells swallowed the glow (playtest note #010).
static func throat_palette(faction: String) -> Dictionary:
	match faction.to_lower():
		"meridian":
			return {
				"style": 1, "shape": "rect",
				"deep": Color(0.08, 0.24, 0.48),
				"mid": Color(0.32, 0.72, 0.98),
				"hot": Color(0.76, 0.92, 1.0),
				"burn": Color(0.92, 0.98, 1.0),
				"base": Color(0.03, 0.06, 0.10),
				"parked_col": Color(0.42, 0.78, 1.0, 0.72),
				"parked_far": Vector2(7.0, 1.5),
				"burn_col": Color(0.84, 0.96, 1.0, 0.96),
			}
		"hullbreakers":
			return {
				"style": 2, "shape": "circle",
				"deep": Color(0.36, 0.07, 0.01),
				"mid": Color(0.92, 0.28, 0.03),
				"hot": Color(1.0, 0.56, 0.10),
				"burn": Color(1.0, 0.84, 0.46),
				"base": Color(0.03, 0.022, 0.018),
				"parked_col": Color(0.90, 0.32, 0.06, 0.74),
				"parked_far": Vector2(11.0, 2.6),
				"burn_col": Color(1.0, 0.68, 0.24, 0.96),
			}
		"chorus":
			return {
				"style": 3, "shape": "vent",
				"deep": Color(0.24, 0.32, 0.04),
				"mid": Color(0.68, 0.78, 0.14),
				"hot": Color(0.86, 0.95, 0.34),
				"burn": Color(0.94, 1.0, 0.58),
				"base": Color(0.06, 0.07, 0.03),
				"parked_col": Color(0.74, 0.84, 0.22, 0.70),
				"parked_far": Vector2(7.0, 1.5),
				"burn_col": Color(0.90, 0.98, 0.48, 0.94),
			}
		"glasswrights":
			# Issue 3904 (Ryan, Dec 13: "glasswrights should be white or silver"): a pearl-silver optic throat, not violet.
			return {
				"style": 4, "shape": "optic",
				"deep": Color(0.34, 0.38, 0.44),
				"mid": Color(0.72, 0.78, 0.86),
				"hot": Color(0.98, 0.97, 0.94),
				"burn": Color(0.97, 0.98, 1.0),
				"base": Color(0.04, 0.05, 0.06),
				"parked_col": Color(0.84, 0.88, 0.94, 0.72),
				"parked_far": Vector2(7.0, 1.4),
				"burn_col": Color(0.94, 0.97, 1.0, 0.96),
			}
		"eclipse":
			return {
				"style": 5, "shape": "ring",
				"deep": Color(0.26, 0.10, 0.58),
				"mid": Color(0.58, 0.34, 0.98),
				"hot": Color(0.78, 0.58, 1.0),
				"burn": Color(0.90, 0.82, 1.0),
				"base": Color(0.025, 0.015, 0.045),
				"parked_col": Color(0.58, 0.34, 0.98, 0.74),
				"parked_far": Vector2(8.0, 1.7),
				"burn_col": Color(0.84, 0.68, 1.0, 0.96),
			}
		_:
			return {
				"style": 0, "shape": "circle",
				"deep": Color(0.42, 0.09, 0.015),
				"mid": Color(0.96, 0.34, 0.05),
				"hot": Color(1.0, 0.62, 0.16),
				"burn": Color(1.0, 0.92, 0.72),
				"base": Color(0.05, 0.025, 0.015),
				"parked_col": Color(0.95, 0.36, 0.08, 0.72),
				"parked_far": Vector2(8.0, 1.7),
				"burn_col": Color(1.0, 0.78, 0.38, 0.96),
			}
