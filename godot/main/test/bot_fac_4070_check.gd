extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# PR 4080 round 2 (issue 4070, R590): --bot-fac on the admiral screen. The pickFaction buttons carry game ids, so the raw
# flag used to match nothing for an old id: --bot-fac deathless fell through to startRun and played the Sunward Crusade.
# The host now reads an old id (deathless) and its game id (eclipse) as the same faction, keeps random (it follows --seed),
# and stops the bot run with an error for an id no button offers. Checked twice: the host's resolve_bot_fac() on its own,
# and the host's real bot step (_smart) on a real campaign admiral screen, pressing what it returns.
# Run: godot --headless --path godot --script res://main/test/bot_fac_4070_check.gd

const Host = preload("res://main/campaign_host.gd")
const Campaign = preload("res://campaign/campaign.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "bot_fac_4070_check")
	_run()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _campaign() -> Campaign:
	var c := Campaign.new()
	var err: String = c.load_tables()
	assert(err == "", err)
	c.fixed_clock = true
	c.admiralScreen()
	return c


# The host reads main.args only, so a bare Node with an args field stands in for main.gd.
static func _main_with(args: Dictionary) -> Node:
	var s := GDScript.new()
	s.source_code = "extends Node\nvar args := {}\n"
	s.reload()
	var m: Node = s.new()
	m.set("args", args)
	return m


func _run() -> void:
	var c0 := _campaign()
	var facs: Array = c0.screen_acts().filter(func(x): return x[0] == "pickFaction").map(func(x): return str(x[1]))
	check(facs.size() == 6 and facs.has("eclipse") and not facs.has("deathless"), "the admiral screen offers six factions by game id (%s)" % str(facs))
	# 1. resolve_bot_fac on its own.
	for pair in [["deathless", "eclipse"], ["eclipse", "eclipse"], ["corsair", "hullbreakers"], ["voidsworn", "sunward"],
			["hegemony", "meridian"], ["ithar", "glasswrights"], ["chorus", "chorus"], [" Deathless ", "eclipse"]]:
		var res: Dictionary = Host.resolve_bot_fac(pair[0], facs, 7)
		check(res.get("fac") == pair[1] and not res.has("error"), "--bot-fac '%s' picks %s (%s)" % [pair[0], pair[1], str(res)])
	var seen := {}
	for s in range(12):
		var res: Dictionary = Host.resolve_bot_fac("random", facs, s)
		check(res.get("fac") == facs[s % facs.size()], "--bot-fac random with --seed %d picks %s (%s)" % [s, facs[s % facs.size()], str(res)])
		seen[res.get("fac")] = true
	check(seen.size() == 6 and Host.resolve_bot_fac("random", facs, -3).get("fac") == facs[3], "random reaches every faction and follows the seed")
	for bad in ["pirates", "", "sunward_crusade", "nem_ithar_4"]:
		var res: Dictionary = Host.resolve_bot_fac(bad, facs, 7)
		check(res.has("error") and not res.has("fac"), "--bot-fac '%s' is refused, never a silent first faction (%s)" % [bad, str(res)])
	check(Host.resolve_bot_fac("eclipse", [], 7).has("error"), "no faction buttons: refused")
	# 2. The host's real bot step on the admiral screen: it presses the faction, and the campaign takes it.
	for pair in [["deathless", "eclipse"], ["eclipse", "eclipse"], ["random", facs[7 % facs.size()]], ["corsair", "hullbreakers"]]:
		var c := _campaign()
		var h = Host.new()
		var m := _main_with({"bot-fac": pair[0], "seed": "7"})
		h.main = m
		h.C = c
		var a = h._smart(c.screen_acts())
		check(a is Array and a[0] == "pickFaction" and str(a[1]) == pair[1], "--bot-fac %s: the bot presses pickFaction %s (%s)" % [pair[0], pair[1], str(a)])
		if a is Array:
			c.act(a[0], a[1])
		check(str(c.picked_faction) == pair[1] and h.errors.is_empty(), "--bot-fac %s: the run is set up as %s (%s)" % [pair[0], pair[1], str(c.picked_faction)])
		var b = h._smart(c.screen_acts())
		check(not (b is Array and b[0] == "pickFaction"), "--bot-fac %s: once picked, the bot moves on" % pair[0])
		h.free()
		m.free()
	# An unknown id stops the bot run with its reason, and nothing is pressed.
	var cb := _campaign()
	var before := str(cb.picked_faction)
	var hb = Host.new()
	var mb := _main_with({"bot-fac": "pirates", "seed": "7"})
	hb.main = mb
	hb.C = cb
	var ab = hb._smart(cb.screen_acts())
	check(ab == null and hb.bot_fac_error != "" and hb.errors.size() == 1 and "pirates" in str(hb.errors[0]),
		"--bot-fac pirates: the bot presses nothing and reports why (%s, %s)" % [str(ab), str(hb.errors)])
	check(hb._smart(cb.screen_acts()) == null and hb.errors.size() == 1 and str(cb.picked_faction) == before,
		"--bot-fac pirates: it stays stopped, reports once, and the faction is unchanged (%s)" % str(cb.picked_faction))
	hb.free()
	mb.free()
	if failures == 0:
		print("BOT FAC CHECK PASS (%d checks)" % checks)
	else:
		printerr("BOT FAC CHECK FAIL (%d of %d)" % [failures, checks])
	quit(0 if failures == 0 else 1)
