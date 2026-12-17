# Issue 3786 finding 5 (Muse bug hunt Dec 13): a captain promoted while no perk can be offered must not lock the run.
# Unreachable at today's tables (14 perks, at most 6 ruled out per hull), so the fixture empties the perk table.
# On main 90b549be the after-battle promotions card opens with no action (and Esc does not close it); with the guard
# the promotion step is skipped for that captain (rank kept, nothing pending) and the run goes on to the map.
#   godot --headless --path godot --script res://campaign/test/perk_offer_empty_3786_test.gd
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const NEXT := ["prizeConfirm", "prizeStep", "salvageStep", "takeSalvage", "rewardNext", "takeBoon", "takeMod", "takeRelic", "takePerk"]
var failures := 0

func _check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: failures += 1; printerr("FAIL  ", message)

func _init() -> void:
	_after_battle()
	_promote_modal()
	print("Issue 3786 empty perk offer check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)

func _campaign():
	var c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		printerr(err); return null
	c.fixed_clock = true
	c.rng.rnd_seed(11)
	c.newRun("vex", "voidsworn")
	return c

# A real first win with every captain one XP short of a rank, and no perk left in the table.
func _after_battle() -> void:
	var c = _campaign()
	if c == null: failures += 1; return
	for s in c.RUN["fleet"]:
		s["cap"]["rank"] = 1.0
		s["cap"]["xp"] = float(c.RANK_XP[2]) - 1.0
	c.PERKS = {}
	c.mapScreen()
	c.act("enterNode", c.availableNodes()[0])
	_check(c.page.get("kind") == "battle", "the first battle opens")
	c.act("battle", "win")
	var seen := []
	var stuck := ""
	for step in range(30):
		if c.modal_d == null: break
		var kind: String = c.modal_d["kind"]
		seen.append(kind)
		var acts: Array = c.screen_acts().filter(func(a): return a[2] == 1 and a[0] in NEXT)
		if acts.is_empty():
			stuck = kind; break
		acts.sort_custom(func(a, b): return NEXT.find(a[0]) < NEXT.find(b[0]))
		c.act(acts[0][0], acts[0][1])
	var ranked: bool = c.RUN["fleet"].any(func(s): return float(s["cap"]["rank"]) >= 2.0)
	_check(ranked, "a captain did reach rank 2 in the win (the fixture promotes)")
	_check(stuck == "", "no after-battle card is left without an action (stuck on '%s', cards %s)" % [stuck, str(seen)])
	_check(c.modal_d == null and c.page.get("kind") == "map", "the run is back on the map (page %s)" % str(c.page.get("kind")))
	_check(c.RUN["fleet"].all(func(s): return float(c.z0(s["cap"].get("pending"))) <= 0.0), "no promotion stays pending")

# The fleet screen's Promote button path (promoteModal) moves straight on.
func _promote_modal() -> void:
	var c = _campaign()
	if c == null: failures += 1; return
	var s: Dictionary = c.RUN["fleet"][0]
	s["cap"]["rank"] = 1.0; s["cap"]["pending"] = 1.0; s["cap"]["offer"] = null
	c.PERKS = {}
	var moved_on := [false]
	c.promoteModal(str(s["uid"]), func(): moved_on[0] = true)
	var opened: bool = c.modal_d != null and c.modal_d["kind"] in ["promote", "promotions"]
	_check(not opened and moved_on[0], "the Promote card does not open empty; the caller's next step runs (opened %s)" % str(opened))
	_check(float(s["cap"]["pending"]) == 0.0 and float(s["cap"]["rank"]) == 1.0, "the captain keeps rank 1 with nothing pending")
