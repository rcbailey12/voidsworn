extends RefCounted
## Issue 3990 (closing issue 3055's roster gap): what a kept battle stage's effects have warmed, so the next battle on the
## stage warms only what is new to it. Before, one new hull (a campaign roster change, another enemy fleet) warmed the
## whole effect set again, and a known roster skipped everything. Now fx.gd warmup() notes what it drew here, and a later
## battle on the same stage asks plan() for the delta and warms just that (fx.gd warmup_delta).
##   hulls:    a hull is its code, faction and mesh count (issue 3055's key: one file and paint on this stage, the
##             quality fixed by battle.gd stage_fits); a new one draws its meshes with the death overlays and its cuttable
##             surfaces. Per vertex format work (melt glow, interiors) is already once per format in fx.gd.
##   weapons:  the faction's munition kits (fx_weapons.gd munition_kits, "<faction>_<look>"): their bodies and projectile
##             stock are the only weapon draws that follow the roster; every weapon effect kind is in the stage-wide set.
##   factions: a faction is new when any of its kits, or the faction itself, is.
##   cards:    the pilot death cards the roster calls for (layers/pilot.gd _card_stock): "card:<event>" for each baked
##             event, "ramp:<faction>" for each fire ramp. They follow the roster too: a Meridian ship adds the cold arc
##             death, whose non-smoke layers use the additive pilot shader, its own pipeline (Artoo on PR 3998).
## Plain data only (strings and counts): the fx node owns it and keeps it across reset_encounter.

var hulls := {}      # hull signature -> true
var weapons := {}    # munition kit "<faction>_<look>" -> true
var factions := {}   # faction id -> true
var cards := {}      # pilot card signature ("card:<event>", "ramp:<faction>") -> true
var warmups := 0     # warm-ups noted on this fx (the full one and every delta)
var last := {}       # the last warm-up's delta, for the load clock and checks


static func hull_sig(s) -> String:
	var code := str(s.hull.code) if s.hull != null else ""
	return "%s|%s|%d" % [code, str(s.faction) if "faction" in s else "", (s.meshes as Array).size()]


# What this roster needs warmed: {"ships": ids whose hull is new, "hulls": the new signatures, "weapons": new kits,
# "factions": factions with anything new, "cards": new pilot card signatures}. kits: fx_weapons.gd munition_kits();
# card_sigs: the roster's pilot card signatures (fx.gd _pilot_card_sigs).
func plan(ships: Dictionary, kits: Dictionary, card_sigs: Array = []) -> Dictionary:
	var ids: Array = []
	var sigs: Array = []
	var new_kits: Array = []
	var facs: Array = []
	for id in ships:
		var s = ships[id]
		var sig := hull_sig(s)
		if not hulls.has(sig):
			ids.append(id)
			if not sigs.has(sig):
				sigs.append(sig)
		var faction := str(s.faction) if "faction" in s else ""
		var fresh := not factions.has(faction)
		for look in kits.get(faction, []):
			var kit := "%s_%s" % [faction, look]
			if not weapons.has(kit):
				fresh = true
				if not new_kits.has(kit):
					new_kits.append(kit)
		if fresh and not facs.has(faction):
			facs.append(faction)
	var new_cards: Array = []
	for sig in card_sigs:
		if not cards.has(sig) and not new_cards.has(sig):
			new_cards.append(sig)
	return {"ships": ids, "hulls": sigs, "weapons": new_kits, "factions": facs, "cards": new_cards}


static func nothing_new(p: Dictionary) -> bool:
	return (p.get("hulls", []) as Array).is_empty() and (p.get("weapons", []) as Array).is_empty() \
		and (p.get("factions", []) as Array).is_empty() and (p.get("cards", []) as Array).is_empty()


func note(p: Dictionary) -> void:
	for sig in p.get("hulls", []):
		hulls[sig] = true
	for kit in p.get("weapons", []):
		weapons[kit] = true
	for faction in p.get("factions", []):
		factions[faction] = true
	for sig in p.get("cards", []):
		cards[sig] = true
	warmups += 1
