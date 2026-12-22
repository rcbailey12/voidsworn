# R1 (Ryan, Nov 1): the playtest switch. godot --headless --path godot --script res://campaign/test/playtest_switch_test.gd
# Off by default in campaign.gd (the parity harnesses), on when the game UI binds; the player's choice overrides; META underneath is untouched.
extends SceneTree
const CampaignScript = preload("res://campaign/campaign.gd")
func _initialize() -> void:
	var C = CampaignScript.new()
	var err = C.load_tables()
	if err != "":
		printerr(err); quit(1); return
	C.META = C.defaultMeta()
	var bad = []
	if C.playtestAll() or C.admiralOwned("malek") or C.legacyHullOn("u_carrier") or C.variantOwned("vs_harrow_t"): bad.append("default must be off in campaign.gd")
	if not C.admiralOwned("kassar"): bad.append("free first admirals stay owned with the switch off")
	C.playtest_default = true
	if not (C.playtestAll() and C.admiralOwned("malek") and C.admiralOwned("khepra") and C.legacyHullOn("u_carrier") and C.legacyHullOn("u_dread") and C.variantOwned("vs_penitent_l")): bad.append("on: every admiral, hull unlock and variant owned")
	if C.legacyHullOn("chest1"): bad.append("on: only the hull unlocks, not war chests")
	# Issue 4311: a variant the switch already owns is not for sale, on the Variants page or by a direct purchase.
	C.META.renown = 1000
	C.prog_tab = "variants"
	var before = JSON.stringify(C.META)
	for id in C.HULL_VARIANTS: C.ACT_buyVariant(id)
	if JSON.stringify(C.META) != before: bad.append("on: buying a variant must spend no renown and record nothing")
	C.legacyScreen()
	if C.page["acts"].any(func(a): return a[0] == "buyVariant"): bad.append("on: the Variants page must offer no purchase")
	C.set_playtest_all(false)
	C.legacyScreen()
	if not C.page["acts"].any(func(a): return a[0] == "buyVariant" and a[1] == "vs_harrow_t"): bad.append("off: the Variants page must offer the unowned variant again")
	C.ACT_buyVariant("vs_harrow_t")
	if float(C.META.renown) != 1000.0 - float(C.HULL_VARIANTS["vs_harrow_t"].cost) or not C.variantOwned("vs_harrow_t"): bad.append("off: a variant costs its renown once and is then owned")
	C.ACT_buyVariant("vs_harrow_t")
	if float(C.META.renown) != 1000.0 - float(C.HULL_VARIANTS["vs_harrow_t"].cost): bad.append("off: an owned variant must not be bought twice")
	C.META.variants.erase("vs_harrow_t")
	C.META.renown = 0
	if C.playtestAll() or C.admiralOwned("malek"): bad.append("the player's off choice must override the default")
	if C.META["admirals"].size() != 1 or C.META["unlocked"].size() != 0 or float(C.META["renown"]) != 0.0: bad.append("META underneath must be untouched")
	C.seed_rng(3730)
	C.META.renown = 1000
	C.META.admirals.thorne = true
	C.newRun("thorne", "glasswrights")
	var cap = C.commandCap()
	if cap != C.fleetCP() + 3: bad.append("Thorne starts with the fleet floor")
	C.RUN = null; C.SAVED_RUN = null
	C.ACT_buyLegacy("cmd1")
	C.newRun("thorne", "glasswrights")
	if C.commandCap() != cap + 2: bad.append("Command Authority I must add both points above Thorne's floor")
	C.RUN = null; C.SAVED_RUN = null
	for unlock in C.PLAYTEST_HULLS: C.META.unlocked[unlock] = true
	var variants := {}
	for id in C.HULL_VARIANTS:
		var v = C.HULL_VARIANTS[id]
		if v.has("arc"): continue
		C.ACT_buyVariant(id)
		var fac = C.HULLS[v.base].fac
		if not variants.has(fac): variants[fac] = []
		variants[fac].append(id)
	if variants.size() != 6: bad.append("all six factions have purchasable variants")
	for fac in variants:
		var admiral = C.ADMIRALS.keys().filter(func(id): return C.ADMIRALS[id].fac == fac and C.admiralOwned(id))[0]
		C.newRun(admiral, fac)
		for yard in 64:
			for hull in C.shipyardStock({}).hulls: variants[fac].erase(hull)
			if variants[fac].is_empty(): break
		if not variants[fac].is_empty(): bad.append("missing from normal " + fac + " stock: " + str(variants[fac]))
		C.RUN = null; C.SAVED_RUN = null
	print("playtest switch: " + ("PASS" if bad.is_empty() else "FAIL " + "; ".join(PackedStringArray(bad))))
	quit(0 if bad.is_empty() else 1)
