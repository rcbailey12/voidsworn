extends RefCounted
# Read-only settings shared by the game and standalone benches.

const PATH := "user://settings.json"
const NEBULA_WAKE_DEFAULT := true
const BATTLE_DECK_COLLAPSED_DEFAULT := false


# Use the same choices as the title and battle menus. JSON numbers parse as floats.
const CHOICES := preload("res://main/title.gd").SETTINGS_CHOICES
const SWITCHES := ["sound", "reduce_flashing", "tips", "fullscreen", "follow", "music", "brisk_camera",
	"taa", "reduce_motion", "nebula_wake_on", "vsync", "battle_log_enabled", "battle_log_collapsed", "colorblind"]
const VOLUMES := ["volume", "music_volume", "effects_volume", "tactical_volume"]


static func _valid(key: String, value: Variant) -> bool:
	if key in SWITCHES:
		return value is bool
	if key in VOLUMES:
		return (value is float or value is int) and is_finite(value) and value >= 0 and value <= 1
	for option in CHOICES[key]:
		if typeof(value) == typeof(option[0]) and value == option[0]:
			return true
	return false


static func read_file(path: String, salvage := false) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or not j.data is Dictionary:
		return null
	var safe := {}
	for key in j.data:
		if not (key in SWITCHES or key in VOLUMES or CHOICES.has(key)):
			continue   # Unknown or retired preferences never enter live settings.
		if _valid(key, j.data[key]):
			safe[key] = j.data[key]
		elif not salvage:
			return null
	return safe


static func read_saved() -> Dictionary:
	for path in [PATH, PATH + ".bak"]:
		var saved: Variant = read_file(path)
		if saved is Dictionary:
			return saved
	# Neither copy is intact. Only override defaults for usable fields in the primary.
	var partial: Variant = read_file(PATH, true)
	return partial if partial is Dictionary else {}


static func nebula_wake(settings: Dictionary, args: Dictionary = {}) -> bool:
	if args.has("nebula_wake"):
		return str(args["nebula_wake"]) == "true"
	# Issue 1079: only the new key counts. Older builds saved an off-by-default value under "nebula_wake".
	return bool(settings.get("nebula_wake_on", NEBULA_WAKE_DEFAULT))


static func battle_deck_collapsed(settings: Dictionary) -> bool:
	return bool(settings.get("battle_deck_collapsed", BATTLE_DECK_COLLAPSED_DEFAULT))
