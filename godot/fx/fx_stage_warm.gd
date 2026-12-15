extends RefCounted
## Issue 3990 (closing issue 3055's roster gap): what a kept battle stage's effects have warmed, so the next battle on the
## stage warms only what is new to it. Before, one new hull (a campaign roster change, another enemy fleet) warmed the
## whole effect set again, and a known roster skipped everything. Now fx.gd warmup() notes what it drew here, and a later
## battle on the same stage asks plan() for the delta and warms just that (fx.gd warmup_delta).
##   hulls:    a hull is its code, faction and mesh count (issue 3055's key), and, from Arm B, its stage asset (the file
##             and paint, fx_ship.gd stage_asset_key), its cut class, the effects quality and every surface's vertex
##             format: the same code reloaded with other vertex attributes or cut as another class is a new hull. A new
##             one draws its meshes with the death overlays and its cuttable surfaces. Per vertex format work (melt glow,
##             interiors) is already once per format in fx.gd.
##   weapons:  the faction's munition kits (fx_weapons.gd munition_kits, "<faction>_<look>"): their bodies and projectile
##             stock are the only weapon draws that follow the roster; every weapon effect kind is in the stage-wide set.
##   factions: a faction is new when any of its kits, or the faction itself, is.
##   loadout:  the guns the roster carries, "<faction>|<kind>|<id>" (Arm B's warm_weapons, fx.gd add_ship). A gun new to the
##             stage on a hull it knows (a weapon-only refit) is resolved under the cover (fx.gd _resolve_gun): its look,
##             weight and W2 round file, never a draw and never fx.rng. It counts as new, so the cover waits the full quiet.
##   cards:    the pilot death cards the roster calls for (layers/pilot.gd _card_stock): "card:<event>" for each baked
##             event, "ramp:<faction>" for each fire ramp. They follow the roster too: a Meridian ship adds the cold arc
##             death, whose non-smoke layers use the additive pilot shader, its own pipeline (Artoo on PR 3998).
## Plain data only (strings and counts): the fx node owns it and keeps it across reset_encounter.

var hulls := {}      # hull signature -> true
var weapons := {}    # munition kit "<faction>_<look>" -> true
var factions := {}   # faction id -> true
var cards := {}      # pilot card signature ("card:<event>", "ramp:<faction>") -> true
var loadout := {}    # gun signature "<faction>|<kind>|<id>" -> true
var warmups := 0     # warm-ups noted on this fx (the full one and every delta)
var last := {}       # the last warm-up's delta, for the load clock and checks


# quality: the fx's effects quality (fx.gd quality), which a kept stage never changes (battle.gd stage_fits); in the
# signature so a sig never outlives it.
static func hull_sig(s, quality := "") -> String:
	var code := str(s.hull.code) if s.hull != null else ""
	var formats := PackedStringArray()
	for m in s.meshes:
		var mi: MeshInstance3D = m as MeshInstance3D if is_instance_valid(m) else null
		if mi == null or mi.mesh == null:
			formats.append("-")
			continue
		var surf := PackedStringArray([str(mi.mesh.get_surface_count())])
		for i in mi.mesh.get_surface_count():
			surf.append(str((mi.mesh as ArrayMesh).surface_get_format(i) if mi.mesh is ArrayMesh else 0))
		formats.append(".".join(surf))
	return "%s|%s|%d|%s|%s|%s|%s" % [code, str(s.faction) if "faction" in s else "", (s.meshes as Array).size(),
		str(s.stage_asset_key) if "stage_asset_key" in s else "", str(s.get_meta("cut_class", "")), quality,
		",".join(formats)]


# The guns one ship carries, [faction, kind, id] each, from a battle view unit (ShipView.u) or an add_ship info: what
# fx.gd add_ship keeps on the ship as warm_weapons.
static func loadout_of(unit: Variant, faction: String) -> Array:
	var out: Array = []
	var guns: Variant = (unit as Dictionary).get("weapons") if unit is Dictionary else null
	if not guns is Array:
		return out
	for w in guns:
		if not w is Dictionary:
			continue
		var sig := [faction, str(w.get("kind", "")), str(w.get("id", w.get("weapon_id", "")))]
		if not out.has(sig):
			out.append(sig)
	return out


static func gun_sig(w: Array) -> String:
	return "%s|%s|%s" % [str(w[0]), str(w[1]), str(w[2])]


# What this roster needs warmed: {"ships": ids whose hull is new, "hulls": the new signatures, "weapons": new kits,
# "factions": factions with anything new, "cards": new pilot card signatures, "loadout": new guns, [faction, kind, id]
# each}. kits: fx_weapons.gd munition_kits(); card_sigs: the roster's pilot card signatures (fx.gd _pilot_card_sigs);
# quality: the fx's effects quality (hull_sig).
func plan(ships: Dictionary, kits: Dictionary, card_sigs: Array = [], quality := "") -> Dictionary:
	var ids: Array = []
	var sigs: Array = []
	var new_kits: Array = []
	var facs: Array = []
	var guns: Array = []
	var gun_sigs := {}
	for id in ships:
		var s = ships[id]
		var sig := hull_sig(s, quality)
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
		for w in s.get_meta("warm_weapons", []):
			var gs := gun_sig(w)
			if not loadout.has(gs) and not gun_sigs.has(gs):
				gun_sigs[gs] = true
				guns.append(w)
	var new_cards: Array = []
	for sig in card_sigs:
		if not cards.has(sig) and not new_cards.has(sig):
			new_cards.append(sig)
	return {"ships": ids, "hulls": sigs, "weapons": new_kits, "factions": facs, "cards": new_cards, "loadout": guns}


static func nothing_new(p: Dictionary) -> bool:
	return (p.get("hulls", []) as Array).is_empty() and (p.get("weapons", []) as Array).is_empty() \
		and (p.get("factions", []) as Array).is_empty() and (p.get("cards", []) as Array).is_empty() \
		and (p.get("loadout", []) as Array).is_empty()


func note(p: Dictionary) -> void:
	for sig in p.get("hulls", []):
		hulls[sig] = true
	for kit in p.get("weapons", []):
		weapons[kit] = true
	for faction in p.get("factions", []):
		factions[faction] = true
	for sig in p.get("cards", []):
		cards[sig] = true
	for w in p.get("loadout", []):
		loadout[gun_sig(w)] = true
	warmups += 1
