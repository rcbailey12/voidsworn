extends RefCounted
# Read-only settings shared by the game and standalone benches.

const PATH := "user://settings.json"
const NEBULA_WAKE_DEFAULT := true
const BATTLE_DECK_COLLAPSED_DEFAULT := false


static func read_file(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var j := JSON.new()   # A damaged file is expected now and then. Parse without an engine error.
	return j.data if j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary else null


static func read_saved() -> Dictionary:
	var saved: Variant = read_file(PATH)
	if not saved is Dictionary:
		saved = read_file(PATH + ".bak")
	return saved if saved is Dictionary else {}


static func nebula_wake(settings: Dictionary, args: Dictionary = {}) -> bool:
	if args.has("nebula_wake"):
		return str(args["nebula_wake"]) == "true"
	# Issue 1079: only the new key counts. Older builds saved an off-by-default value under "nebula_wake".
	return bool(settings.get("nebula_wake_on", NEBULA_WAKE_DEFAULT))


static func battle_deck_collapsed(settings: Dictionary) -> bool:
	return bool(settings.get("battle_deck_collapsed", BATTLE_DECK_COLLAPSED_DEFAULT))
