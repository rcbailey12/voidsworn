extends RefCounted
# Issue 3010: click to first order, timed in the real game. Off unless the environment variable VS_LOAD_CLOCK names a
# file; then each battle the player starts appends one JSON line there and prints one [loadclock] line. An environment
# variable, not a command-line flag, so the game still takes the plain player launch (main.player_launch()).
# The clock starts on the click (title Quick battle, the sector map's Jump), every stamp after it is the time since the
# click, and it stops on the first frame the battle takes an order. A stage runs from its stamp to the next stamp.
# picker_shown to picker_done is the player choosing a skill target before the load: counted apart as human time.
# Off, every call returns on its first line (one static bool).

static var path := OS.get_environment("VS_LOAD_CLOCK")
static var on := path != ""
static var active := false
static var kind := ""
static var count := 0
static var t0 := 0
static var marks: Array = []   # not GPU: stage names and microsecond times
static var notes := {}   # not GPU: numbers and text copied from the battle (seed, ships, load stats)
# Set only by main/load_clock_drive.gd (VS_LOAD_CLOCK_QUICK_SEED): every timed Quick battle plays the same fleets and map,
# so a first and a repeat battle differ only by what the game has warm. 0 (the player's game): a fresh roll as always.
static var quick_seed := 0
# Issue 3055: set only by the drive's combat proof: more battle arguments for its Quick battles (enemy faction, map,
# encounter, sky). Empty in the player's game.
static var quick_extra := {}   # not GPU: plain strings and numbers

# Each stage's group for the summary. Phase names are battle.gd load_phase values; the rest are stamps below.
const GROUPS := {
	"click": "scene load", "handoff": "scene load", "scene_ready": "scene load", "scene_instanced": "fleet build",
	"rules_ready": "fleet build", "picker_done": "fleet build",
	"start": "board and world", "board_build": "board and world", "board": "board and world", "world_build": "board and world",
	"ships": "ship import", "ship_warm": "ship import", "after_ships": "ship import",
	"world": "world finish", "planet": "world finish", "pull_back": "world finish", "hull_debris": "world finish",
	"stage_in": "effects", "arrival_warm": "effects", "prepare_hulls": "effects", "fx_warmup": "effects", "wreck_hulk_warm": "effects", "cut_finish": "effects",
	"camera_back": "UI", "settle": "UI", "cover_drop": "UI",
	"opening_runner": "opening", "opening_batch": "opening", "opening_banner": "opening", "opening_banner_done": "opening",
	"opening_phase": "opening", "opening_sync": "opening", "opening_handoff": "opening", "opening_ready_wait": "opening",
	"opening_threat": "opening", "opening_threat_done": "opening",
	"picker_shown": "player choosing (not load)",
}


static func click(what: String) -> void:
	if not on:
		return
	active = true
	kind = what
	count += 1
	t0 = Time.get_ticks_usec()
	marks = [["click", 0]]
	notes = {}
	print("[loadclock] click %d (%s) at %d ms" % [count, what, Time.get_ticks_msec()])


static func mark(stage: String) -> void:
	if not on or not active:
		return
	marks.append([stage, Time.get_ticks_usec() - t0])


static func note(key: String, value) -> void:
	if not on or not active:
		return
	notes[key] = value


# The battle takes its first order: close this battle's line.
static func first_order() -> void:
	if not on or not active:
		return
	mark("first_order")
	active = false
	var stages := {}
	var order: Array = []
	for i in marks.size() - 1:
		var s: String = marks[i][0]
		if not stages.has(s):
			stages[s] = 0
			order.append(s)
		stages[s] += int(marks[i + 1][1]) - int(marks[i][1])
	var total := int(marks[-1][1])
	var human := int(stages.get("picker_shown", 0))
	var cover := -1
	for m in marks:
		if m[0] == "cover_drop":
			cover = int(m[1])
	var groups := {}
	for s in order:
		var g: String = GROUPS.get(s, "other")
		groups[g] = int(groups.get(g, 0)) + int(stages[s])
	var top: Array = order.filter(func(s): return s != "picker_shown")
	top.sort_custom(func(a, b): return int(stages[a]) > int(stages[b]))
	var ms := func(us: int) -> float: return snappedf(us / 1000.0, 0.1)
	var row := {"n": count, "kind": kind, "repeat": count > 1, "total_ms": ms.call(total), "load_ms": ms.call(total - human),
		"workload": notes.get("workload", {}), "human_ms": ms.call(human), "cover_drop_ms": ms.call(cover) if cover >= 0 else null,
		"stages_ms": {}, "groups_ms": {}, "top3": [], "marks_ms": [], "notes": notes}
	for s in order:
		row["stages_ms"][s] = ms.call(int(stages[s]))
	for g in groups:
		row["groups_ms"][g] = ms.call(int(groups[g]))
	for s in top.slice(0, 3):
		row["top3"].append([s, ms.call(int(stages[s]))])
	for m in marks:
		row["marks_ms"].append([m[0], ms.call(int(m[1]))])
	print("[loadclock] battle %d (%s): click to first order %.1f s, load %.1f s, top %s" % [count, kind, total / 1e6, (total - human) / 1e6, str(row["top3"])])
	var f: FileAccess = null
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		if f != null:
			f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[loadclock] could not write %s" % path)
		return
	f.store_line(JSON.stringify(row))
	f.close()
