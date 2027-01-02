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

const CUT_FORMAT := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT \
	| Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2 | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
const FORMAT_MASK := ((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES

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
	var authored := 1 if (s.hull != null and bool(s.hull.authored)) else 0
	var dfaces := (s.hull.destruct_faces as Dictionary).size() if (s.hull != null and "destruct_faces" in s.hull) else 0
	return "%s|%s|%d|%s|%s|%s|%s|a%d.%d" % [code, str(s.faction) if "faction" in s else "", (s.meshes as Array).size(),
		str(s.stage_asset_key) if "stage_asset_key" in s else "", str(s.get_meta("cut_class", "")), quality,
		",".join(formats), authored, dfaces]


# Issue 5387 (Order 5D): vertex formats produced by fx_death.gd _cut_surface and fx_death_section.gd
# _section_room_charts for a cut wreck interior surface. Live destruct_v2 hulls (e.g. V17_37 R3) carry
# CUSTOM0 (TEXCOORD_2) and ARRAY_FLAG_COMPRESS_ATTRIBUTES on their uncut meshes; cut pieces drop CUSTOM0,
# add INDEX, ensure NORMAL/TANGENT/TEX_UV on non-Chorus rooms, and clear ARRAY_FLAG_COMPRESS_ATTRIBUTES
# whenever mixed trim charts are repaired. Warming interior_v2_wreck on these formats eliminates the +5
# surface/specialization pipeline compile spike on split frames.
static func cut_interior_formats_for_format(raw_fmt: int, organic := false) -> PackedInt64Array:
	var out := PackedInt64Array()
	var masked := raw_fmt & FORMAT_MASK
	var base_cut := (masked & (CUT_FORMAT | Mesh.ARRAY_FORMAT_COLOR)) | Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_INDEX
	if base_cut != 0:
		out.append(base_cut)
	if not organic:
		var room_cut := base_cut | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_TEX_UV
		if not out.has(room_cut):
			out.append(room_cut)
		var uncompressed := room_cut & ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
		if not out.has(uncompressed):
			out.append(uncompressed)
	return out


static func wreck_interior_formats_for_mesh(mi: MeshInstance3D, is_interior: Callable, organic := false,
		all_surfaces := false) -> PackedInt64Array:
	var out := PackedInt64Array()
	if mi == null or not (mi.mesh is ArrayMesh):
		return out
	var arr := mi.mesh as ArrayMesh
	for si in arr.get_surface_count():
		if not all_surfaces and not bool(is_interior.call(arr.surface_get_material(si))):
			continue
		for fmt in cut_interior_formats_for_format(arr.surface_get_format(si), organic):
			if not out.has(fmt):
				out.append(fmt)
	return out


static func wreck_interior_formats(sh, is_interior: Callable) -> PackedInt64Array:
	var out := PackedInt64Array()
	if sh == null or sh.hull == null or not bool(sh.hull.authored):
		return out
	var organic := str(sh.faction) == "chorus"
	for m in sh.meshes:
		var mi: MeshInstance3D = m as MeshInstance3D if is_instance_valid(m) else null
		if mi == null:
			continue
		for fmt in wreck_interior_formats_for_mesh(mi, is_interior, organic, false):
			if not out.has(fmt):
				out.append(fmt)
	if "destruct_faces" in sh.hull:
		for raw_face in (sh.hull.destruct_faces as Dictionary).values():
			var face: MeshInstance3D = raw_face as MeshInstance3D if is_instance_valid(raw_face) else null
			if face == null:
				continue
			for fmt in wreck_interior_formats_for_mesh(face, is_interior, organic, true):
				if not out.has(fmt):
					out.append(fmt)
	return out


# Pre-warm the wreck interior shader (interior v2 wreck) on every cut interior vertex format of `smi`
# (and optionally its transparent dissolve and depth-prime passes) via fx._warm_piece_surface. Deduplicated
# globally by fx._warm_seen so each (shader, format, trans, shadow) compiles at most once per stage,
# without inserting warmup entries into fx._wreck_interiors.
static func warm_wreck_interior_mesh(fx, tmp: Node3D, sh, smi: MeshInstance3D, dissolve := false) -> int:
	if fx == null or tmp == null or sh == null or sh.hull == null or not bool(sh.hull.authored):
		return 0
	if not fx.BREACH.v2_on() or smi == null or not (smi.mesh is ArrayMesh):
		return 0
	var formats := wreck_interior_formats_for_mesh(smi, fx.HULL.interior_material, str(sh.faction) == "chorus", false)
	if formats.is_empty():
		return 0
	var wreck_mat: Material = fx.HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": -1},
		fx.BREACH.wound_of(str(sh.faction)), float(sh.hull.L), 0.0)
	var depth_slag: Material = fx.DEATH._slag_material({}) if dissolve else null
	var trans := 0.5 if dissolve else 0.0
	for fmt in formats:
		fx._warm_piece_surface(tmp, int(fmt), wreck_mat, false, trans, true)
		if dissolve and depth_slag != null:
			fx._warm_piece_surface(tmp, int(fmt), depth_slag, false, 0.999, false)
	return formats.size()


static func warm_wreck_destruct_faces(fx, tmp: Node3D, sh, dissolve := false) -> int:
	if fx == null or tmp == null or sh == null or sh.hull == null or not bool(sh.hull.authored):
		return 0
	if not fx.BREACH.v2_on() or not ("destruct_faces" in sh.hull):
		return 0
	var faces: Dictionary = sh.hull.destruct_faces
	if faces.is_empty():
		return 0
	var organic := str(sh.faction) == "chorus"
	var formats := PackedInt64Array()
	for raw_face in faces.values():
		var face: MeshInstance3D = raw_face as MeshInstance3D if is_instance_valid(raw_face) else null
		if face == null:
			continue
		for fmt in wreck_interior_formats_for_mesh(face, fx.HULL.interior_material, organic, true):
			if not formats.has(fmt):
				formats.append(fmt)
	if formats.is_empty():
		return 0
	var wreck_mat: Material = fx.HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": -1},
		fx.BREACH.wound_of(str(sh.faction)), float(sh.hull.L), 0.0)
	var slag_mat: Material = fx.DEATH._slag_material({})
	var trans := 0.5 if dissolve else 0.0
	for fmt in formats:
		fx._warm_piece_surface(tmp, int(fmt), wreck_mat, false, trans, true)
		fx._warm_piece_surface(tmp, int(fmt), slag_mat, false, trans, true)
		if dissolve:
			fx._warm_piece_surface(tmp, int(fmt), slag_mat, false, 0.999, false)
	return formats.size()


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
