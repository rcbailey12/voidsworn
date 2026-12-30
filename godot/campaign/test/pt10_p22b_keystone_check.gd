# Issue 4933: the real flagship rewards, including Continue and the full-run bot's choice.
extends SceneTree
const Campaign = preload("res://campaign/campaign.gd")
const Rules = preload("res://rules/rules.gd")
const Policy = preload("res://rules/sim/sim_run_policy.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const Scale = preload("res://ui/ui_scale.gd")
class RewardUI extends UI:
	func _map() -> Control: return Control.new()

var c := Campaign.new()
var battle := Rules.new()
var failed := false

func check(ok, message: String) -> void:
	if not ok:
		printerr("FAIL: " + message)
		failed = true

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var error := c.load_tables()
	if error == "": error = battle.load_tables(Rules.TABLES_PATH)
	if error != "": printerr(error); quit(1); return
	c.persist_on = false
	c.fixed_clock = true
	var factions := {}
	for adm in c.ADMIRALS:
		factions[c.ADMIRALS[adm].fac] = true
		for alt in [false, true]: _campaign(adm, alt)
	check(c.ADMIRALS.size() == 24 and factions.size() == 6, "24 admirals and all six factions")
	_old_save()
	_pool()
	_depleted()
	_upgrades()
	await _cards()
	if not failed: print("PASS: 48 flagship runs, 24 admirals, 6 factions, saved picks, vault and 21 Mk II bonuses")
	quit(int(failed))

func _launch(adm: String, alt := false) -> void:
	c.seed_rng(4933)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META.admirals[adm] = true
	c.META.mastery[adm] = c.LINEAGE_XP[1]
	c.newRun(adm, c.ADMIRALS[adm].fac, {"alt": alt})
	c._set_aspect("bulwark")
	c.mapScreen()

func _win() -> void:
	var boss: Dictionary = c.RUN.map.cols.back()[0]
	c.RUN.pos = boss.id
	c.RUN.curNode = boss.id
	c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id}, "kills": 1, "rounds": 3, "lost": [], "xp": []})

func _reload() -> void:
	var text := c.save_text()
	c.RUN = null
	c.W.clear()
	c.load_save_text(text)
	c.act("continueRun")

func _campaign(adm: String, alt: bool) -> void:
	var label := "%s alt=%s" % [adm, alt]
	_launch(adm, alt)
	_win()
	c.act("rewardNext")
	if c.modal_d == null or not c.modal_d.data.get("keystone", false):
		check(false, label + " missing Keystone"); return
	var cards: Array = c.modal_d.data.offer.duplicate(true)
	var seen := {}
	for card in cards:
		var row: Dictionary = c.BOONS[card.id]
		check((row.has("leg") or row.has("duo")) and not c.hasBoon(card.id), label + " new special")
		check(c.boonUseful(card.id, c.fleetKit()) and not seen.has(card.id), label + " usable and unique " + card.id)
		seen[card.id] = true
	check(seen.size() == 3 and c.screen_acts().size() == 3, label + " three choices")
	check(c.boonReroll("iron", 1) == null, label + " cannot buy an ordinary reroll")
	_reload()
	var signature := func(o): return "%s:%d" % [o.id, int(o.r)]
	check(c.modal_d.data.offer.map(signature) == cards.map(signature), label + " offer persisted")
	var index := Policy.new(c).pick_boon(cards)
	var key: String = cards[index].id
	c.act("takeBoon", index)
	c.act("takeBoon", index)
	_reload()
	check(c.modal_d.kind == "relic" and c.RUN.keystone == key and c.hasBoon(key), label + " saved at vault")
	check(c.RUN.boons.filter(func(b): return b.id == key).size() == 1, label + " exactly one grant")
	c.act("takeRelic", c.modal_d.data.opts[0])
	check(c.RUN.sector == 2 and c.RUN.keystone == key and not c.RUN.has("keystoneII"), label + " sector two")
	check(not c.coreEatEligible().any(func(core): return c.eatsCoreBoon({"id": key}, core)), label + " no Keystone sacrifice")
	var count: int = c.RUN.boons.size()
	_win()
	check(c.RUN.keystoneII and c.modal_d.data.extra.contains("Mk II"), label + " upgraded on victory")
	_reload()
	check(c.RUN.keystoneII and c.RUN.keystone == key and c.RUN.boons.size() == count, label + " upgrade survives reload")
	c.act("rewardNext")
	check(c.modal_d.kind == "boon" and not c.modal_d.data.has("keystone") and key not in c._offer_ids(c.modal_d.data.offer), label + " ordinary second signal")

func _old_save() -> void:
	_launch("vex")
	c.RUN.sector = 2
	_win()
	check(c.RUN.reward.rw.k == "keystone", "Sector 2 offers a missing Keystone")
	c.RUN.reward.rw = {"k": "boon", "p": "iron", "min": 1}
	c.saveRun()
	_reload()
	c.act("rewardNext")
	check(c.modal_d.data.get("keystone") == true, "older victory upgraded on Continue")
	c.act("takeBoon", 0)
	check(c.hasBoon(c.RUN.keystone) and not c.RUN.has("keystoneII"), "fresh replacement is Mk I")

func _pool() -> void:
	_launch("vex")
	c.RUN.boons = [{"id": "e_kindle", "r": 1}, {"id": "e_chain", "r": 0}]
	for i in 40:
		var cards := c.keystoneOffer()
		check(c.eatsCoreBoon(cards[0], "ember") and c.eatsCoreBoon(cards[1], "iron"), "most held then Aspect")
	c.RUN.boons = [{"id": "L_star", "r": 3}]
	for i in 40:
		var ids := c._offer_ids(c.keystoneOffer())
		check(ids.size() == 3 and "L_star" not in ids and "d_ionlance" not in ids, "held and cancelled cards excluded")
	for adm in c.ADMIRALS:
		if c.ADMIRALS[adm].fac != "eclipse": continue
		_launch(adm)
		c.RUN.boons = [{"id": "L_iron", "r": 3}, {"id": "L_ember", "r": 3}]
		var ids := c._offer_ids(c.keystoneOffer())
		ids.sort()
		var expected := ["d_hunter", "d_ironbrood", "d_deadlock", "d_arcflash", "d_burnrun"]
		if c.fleetKit().has("lance"): expected.append_array(["L_star", "d_ionlance", "d_solarlance"])
		check(ids.size() == 3 and ids.all(func(id): return id in expected), "%s: %s, kit %s" % [adm, ids, c.fleetKit()])
	# Issue 5129 (P3-04): ordinary One Clean Line also excludes Ion Lance across offers, rerolls and short pools.
	var sig := func(offer): return offer.map(func(o): return "%s:%d" % [o["id"], int(o["r"])])
	_launch("vorn")
	c._set_aspect("admiral")
	c.RUN.sector = 2
	check(c.ensureHunter() != null, "vorn sector 2 hunter ready")
	c.RUN.patrons = ["star", "storm", "ember", "iron"]
	c.META.favour = {"star": 8, "iron": 2}
	c.RUN.boons = [{"id": "a_aim", "r": 0}, {"id": "a_lance", "r": 0}, {"id": "d_deadlock", "r": 1}]
	c.RUN.keystone = "d_deadlock"
	check(c.boonOfferDuos("storm") == ["d_ionlance"], "vorn stock Storm Duo is Ion Lance")
	c.seed_rng(87)
	var control := c.rollBoonOffer("storm", 0)
	check(sig.call(control) == ["s_cap:0", "s_regen:0", "d_ionlance:0"] and c.rng.rng_u32() == 0x695bcfff,
		"seed 87 without L_star draws Ion Lance in slot three")
	c.RUN.boons.append({"id": "d_ionlance", "r": 0})
	check(c.legendaryFor("star", 1) == "L_star", "ordinary Ion Lance still allows One Clean Line")
	c.RUN.keystone = "d_ionlance"
	check(c.legendaryFor("star", 1) == null, "Keystone Ion Lance blocks One Clean Line")
	c.RUN.boons.remove_at(c.RUN.boons.size() - 1)
	c.RUN.keystone = "L_star"
	check(not c.hasBoon("L_star") and not c.boonUseful("d_ionlance", c.fleetKit()) and c.boonOfferDuos("storm").is_empty(),
		"Keystone L_star excludes Ion Lance without a cached boon")
	c.RUN.keystone = "d_deadlock"
	c.RUN.boons.append({"id": "L_star", "r": 3})
	check(c.boonOfferDuos("storm").is_empty() and "d_ionlance" not in c.boonOfferCan("star", 1)
		and "d_ionlance" not in c.boonOfferCan("storm", 0), "ordinary L_star excludes Ion Lance from offers")
	c.RUN.boons.append({"id": "i_plate", "r": 0})
	check(c.boonOfferDuos("storm") == ["d_bastion"], "ordinary L_star still allows Storm to offer Fortress")
	c.RUN.boons.remove_at(c.RUN.boons.size() - 1)
	c.seed_rng(87)
	var guarded := c.rollBoonOffer("storm", 0)
	check(sig.call(guarded) == ["s_cap:0", "s_regen:0", "i_plate:0"] and c.rng.rng_u32() == 0x8f04dc15,
		"seed 87 with ordinary L_star keeps the third ordinary slot")
	c.RUN.credits = 100
	c.RUN.boonRerolls = 0
	c.RUN.reward = {"kind": "battle", "stage": "pick", "rw": {"k": "boon", "p": "storm", "min": 0}, "boonOffer": guarded.duplicate(true)}
	check(c.resumeReward() and sig.call(c.modal_d.data.offer) == ["s_cap:0", "s_regen:0", "i_plate:0"], "resumed guarded Storm offer")
	c.ACT_boonReroll("storm:0")
	var paid := ["s_ion:0", "s_regen:1", "s_arc:0"]
	check(sig.call(c.modal_d.data.offer) == paid and c.rng.rng_u32() == 0x1e09b7d3
		and c.hullFunds() == 75.0 and c.RUN.reward.get("rerolled") == true and not c.boonRerollOk("storm", 0),
		"paid Storm reroll spends 25 credits, matches seeded hand and locks second reroll")
	_reload()
	check(sig.call(c.modal_d.data.offer) == paid and c.hullFunds() == 75.0 and c.RUN.reward.get("rerolled") == true
		and not c.boonRerollOk("storm", 0) and c.screen_acts().any(func(a): return a[0] == "boonReroll" and a[2] == 0),
		"Continue keeps paid hand and disables another reroll")
	c.RUN.reward = {"kind": "battle", "stage": "pick", "rw": {"k": "boon", "p": "storm", "min": 0}, "boonOffer": control.duplicate(true)}
	c.saveRun()
	_reload()
	check(sig.call(c.modal_d.data.offer) == ["s_cap:0", "s_regen:0", "d_ionlance:0"],
		"Continue preserves an already saved legacy Ion Lance offer")
	c.RUN.patrons = ["star", "storm"]
	for id in c.boonOfferPool("storm"):
		if id not in ["s_cap", "s_regen"]: c.RUN.boons.append({"id": id, "r": 0})
	check("d_ionlance" not in c.boonOfferCan("star", 1) and c.boonOfferCan("storm", 0) == ["s_cap", "s_regen"],
		"short Storm pool excludes Ion Lance and leaves only two ordinary cards")
	c.RUN.credits = 100
	c.RUN.boonRerolls = 0
	var funds := c.hullFunds()
	c.RUN.reward = {"kind": "battle", "stage": "pick", "rw": {"k": "boon", "p": "storm", "min": 0}, "boonOffer": null}
	check(c.resumeReward(), "resume fresh short Storm reward")
	var short_ids := c._offer_ids(c.modal_d.data.offer)
	short_ids.sort()
	var short_sig: Array = sig.call(c.modal_d.data.offer)
	var rng_word := c.rng.rng_u32()
	check(short_ids == ["s_cap", "s_regen"] and c.hullFunds() == funds + 60.0
		and c.boonReroll("storm", 0) == null and c.rng.rng_u32() == rng_word and c.hullFunds() == funds + 60.0,
		"short Storm offer pays +60 once and refuses reroll without touching RNG")
	_reload()
	check(sig.call(c.modal_d.data.offer) == short_sig and c.hullFunds() == funds + 60.0
		and c.boonReroll("storm", 0) == null and c.rng.rng_u32() == rng_word,
		"Continue keeps short Storm offer without a second payout or reroll")

func _depleted() -> void:
	# A surviving drone with nine of its eleven usable powers cannot fill a third slot.
	for pick in [0, 1, -1]:
		_launch("matriarch")
		c.RUN.fleet = [c.newShip("b_drone")]
		c.ensureFlagship()
		c.RUN.boons = [{"id": "d_jugg", "r": 1}, {"id": "d_hunter", "r": 1}, {"id": "L_rook", "r": 3},
			{"id": "d_ironbrood", "r": 1}, {"id": "d_deadlock", "r": 1}, {"id": "d_arcram", "r": 1},
			{"id": "d_arcflash", "r": 1}, {"id": "d_apexrush", "r": 1}, {"id": "d_burnrun", "r": 1}]
		if pick == -1: c.RUN.boons.append_array([{"id": "L_iron", "r": 3}, {"id": "L_ember", "r": 3}])
		_win()
		c.act("rewardNext")
		if pick >= 0:
			_reload()
			var ids := c._offer_ids(c.modal_d.data.offer)
			check(ids.size() == 2 and "L_iron" in ids and "L_ember" in ids, "two usable cards remain")
			check(c.screen_acts().size() == 2 and Policy.new(c).pick_boon(c.modal_d.data.offer) in [0, 1], "only two legal actions")
			c.act("takeBoon", 2)
			check(c.modal_d.kind == "boon" and c.RUN.boons.size() == 9, "out of range pick does nothing")
			c.act("takeBoon", pick)
			check(c.RUN.keystone == ids[pick], "both remaining picks work")
		check(c.modal_d.kind == "relic" and c.hasBoon(c.RUN.keystone), "depleted collection reaches vault")
		check(c.RUN.boons.size() == (11 if pick == -1 else 10), "no duplicate or empty grant")
		c.act("takeRelic", c.modal_d.data.opts[0])
		check(c.RUN.sector == 2, "depleted collection can advance")

func _upgrades() -> void:
	_launch("vex")
	var ship: Dictionary = c.flagshipOf()
	var specials: Array = c.BOONS.keys().filter(func(id): return c.BOONS[id].has("duo") or c.BOONS[id].has("leg"))
	check(specials.size() == 21 and Rules.KEYSTONE_II.size() == 21, "all 21 upgrades")
	for id in specials:
		c.RUN.boons = [{"id": id, "r": 3 if c.BOONS[id].has("leg") else 1}]
		c.RUN.keystone = id
		c.RUN.erase("keystoneII")
		battle.RUN = c.RUN
		var before_s: Dictionary = battle.derive(ship)
		var before: Dictionary = before_s.fx
		c.RUN.keystoneII = true
		var u_after: Dictionary = battle.makeUnit("player", ship.tpl, {"ship": ship, "preview": true})
		var after: Dictionary = u_after.fx
		check(before != after and after == c.derive(ship).fx and after == battle.derive(ship).fx, id + " real combat effect, no stacking")
		if id == "d_ironbrood":
			check(u_after.hullRegen > before_s.hullRegen and u_after.hullRegen == c.derive(ship).hullRegen, id + " Mk II raises unit hullRegen")
		check(battle.makeUnit("enemy", ship.tpl, {"preview": true}).fx.is_empty(), id + " no enemy bonus")

func _cards() -> void:
	var ui := RewardUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	ui.teaching.disabled = true
	root.content_scale_size = Vector2i.ZERO
	for size in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = size
		for scale in [1.0, 1.15, 1.3]:
			Scale.set_player(scale)
			_launch("anuket")
			_win()
			c.act("rewardNext")
			for frame in 5: await process_frame
			var cards: Array = ui._offer_cards("boon")
			check(cards.size() == 3 and cards.all(func(card): return card.tooltip_text.contains("Mk II:")), "three upgrade previews")
			check(ui._modal_scroll.get_h_scroll_bar().max_value <= ui._modal_scroll.size.x + 1, "cards fit %s at %s" % [size, scale])
			check(ui._pick.at == -1 and ui._pick.select_by_key(1), "second card selected by key")
			ui._pick.confirm()
			for frame in 5: await process_frame
			check(c.modal_d.kind == "relic" and ui.modal_box.find_children("*", "Label", true, false).any(
				func(l): return l.text == c.keystoneTitle() and l.tooltip_text.contains("Mk II:")), "vault names the Keystone and its upgrade")
	Scale.set_player(1.0)
	ui.queue_free()
	for frame in 3: await process_frame
	preload("res://render/static_caches.gd").clear_all()
