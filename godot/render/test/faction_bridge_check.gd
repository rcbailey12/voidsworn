extends SceneTree
# R590 (issue 4070, Wave 3 Sub-PR 3.2): the faction id bridge. Game code, tables and saves name the six factions by their
# game ids (sunward, hullbreakers, glasswrights, eclipse, meridian, chorus); asset files and asset-pipeline data keep the
# old stems (voidsworn, corsair, ithar, deathless, hegemony, chorus) behind godot/rules/faction_ids.gd. This check feeds
# every asset reader both spellings of all six factions and wants the same answer from each, and it wants every hash, seed
# and salt that names a faction to be built from the stem, so a run, a cache key or a saved memory id made before the
# rename still matches.
# Run: godot --headless --path godot --script res://render/test/faction_bridge_check.gd

const GUARD = preload("res://tools/ci/check_guard.gd")
const FactionIds = preload("res://rules/faction_ids.gd")
const FLOOK = preload("res://fx/faction_look.gd")
const LOOK = preload("res://render/look.gd")
const HT = preload("res://render/hull_table.gd")
const WING = preload("res://render/squadron_wing.gd")
const WEAP = preload("res://fx/fx_weapons.gd")
const PILOT = preload("res://fx/layers/pilot.gd")
const DEATH = preload("res://fx/fx_death.gd")
const Sfx = preload("res://audio/sfx.gd")
const Mix = preload("res://audio/weapon_mix.gd")
const Music = preload("res://music/music_player.gd")
const Portraits = preload("res://portraits/portraits.gd")
const MapCrest = preload("res://ui/campaign/crest.gd")
const CareerCrest = preload("res://ui/career/crest.gd")
const LIVING = preload("res://world/world_living.gd")
const WORLD = preload("res://world/world.gd")
const SKY = preload("res://world/world_sky.gd")
const A4P = preload("res://assets/ships/a4_props.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Arc = preload("res://story/arc.gd")
const Rival = preload("res://story/rival.gd")

const GAME := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const STEM := {"sunward": "voidsworn", "meridian": "hegemony", "hullbreakers": "corsair", "glasswrights": "ithar",
	"eclipse": "deathless", "chorus": "chorus"}

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "faction_bridge_check")
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	_bridge()
	_looks()
	_hulls()
	_effects()
	await _sound()
	_portraits()
	_wrecks()
	_seeds()
	_salts()
	if failures == 0:
		print("FACTION BRIDGE CHECK PASS (%d checks)" % checks)
	else:
		printerr("FACTION BRIDGE CHECK FAIL (%d of %d)" % [failures, checks])
	quit(0 if failures == 0 else 1)


# 1. The bridge itself: both directions, idempotent, unknown ids pass through, the map is exactly the five renames.
func _bridge() -> void:
	var legacy: Dictionary = FactionIds.legacy_map()
	check(legacy.size() == 5 and not legacy.has("chorus"), "five old ids rename; chorus keeps its id")
	for g in GAME:
		var s: String = STEM[g]
		check(FactionIds.canon(s) == g and FactionIds.canon(g) == g, "%s: canon takes %s and %s to the game id" % [g, s, g])
		check(FactionIds.stem(g) == s and FactionIds.stem(s) == s, "%s: stem takes %s and %s to the stem %s" % [g, g, s, s])
		check(FactionIds.is_legacy(s) == (s != g) and not FactionIds.is_legacy(g), "%s: only the old spelling is legacy" % g)
	check(FactionIds.canon("obj") == "obj" and FactionIds.stem("") == "" and FactionIds.canon("nem_ithar_4") == "nem_ithar_4",
		"unknown and compound ids pass through unchanged")
	var notes := []
	var tree := {"ithar": ["voidsworn", "nem_corsair_2", {"f": "deathless"}], "x": "hegemony_0"}
	var out = FactionIds.migrate_tree(tree, notes, "t")
	check(out == {"glasswrights": ["sunward", "nem_corsair_2", {"f": "eclipse"}], "x": "hegemony_0"} and tree.has("ithar"),
		"migrate_tree renames whole keys and values in a copy, never a compound id")
	check(notes.size() == 1 and str(notes[0]).begins_with("t: 3 faction ids renamed"), "one note names the renames (%s)" % str(notes))


# 2. Faction looks, the ship look tables and the detail maps.
func _looks() -> void:
	for g in GAME:
		var s: String = STEM[g]
		check(FLOOK.has(g) and FLOOK.has(s) and not FLOOK.of(g).is_empty() and FLOOK.of(g) == FLOOK.of(s),
			"%s: faction_looks.json reads the same by game id and by %s" % [g, s])
		check(FLOOK.core(g) == FLOOK.core(s) and FLOOK.hull_finish(g) == FLOOK.hull_finish(s), "%s: core colour and hull finish match" % g)
		check(LOOK.read_of(g) == LOOK.read_of(s), "%s: the ship look read band matches" % g)
		var dm: Array = LOOK.detail_maps(g)
		var ds: Array = LOOK.detail_maps(s)
		check(dm.size() == 3 and ds.size() == 3 and (dm[0] as Texture2D).resource_path == (ds[0] as Texture2D).resource_path,
			"%s: the micro-detail maps load by either id (%s)" % [g, (dm[0] as Texture2D).resource_path if dm.size() == 3 else "none"])
		var m := LOOK.hull(StandardMaterial3D.new(), s, true)
		check(m.get_meta("look_hull", "") == g, "%s: a finished hull is marked with the game id, whatever id it was given" % g)


# 3. Hull codes: the AI table is keyed by game id; a bench row or manifest stem finds the same hull.
func _hulls() -> void:
	for g in GAME:
		var s: String = STEM[g]
		check(HT.code_for(g, "Frigate") != "" and HT.code_for(g, "Frigate") == HT.code_for(s, "Frigate"),
			"%s: the frigate hull is %s by either id" % [g, HT.code_for(g, "Frigate")])
	var man: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ships/manifest.json"))
	var roles := {}
	for code in man.get("ships", {}):
		var row: Dictionary = man["ships"][code]
		if row.has("wing_role"):
			roles["%s|%s" % [row.get("faction", ""), row["wing_role"]]] = code
	check(not roles.is_empty(), "the manifest lists strike craft by stem and wing role")
	for key in roles:
		var stem := str(key).get_slice("|", 0)
		var kind := str(key).get_slice("|", 1)
		var g := FactionIds.canon(stem)
		check(WING._model_code(g, kind) == roles[key] and WING._model_code(stem, kind) == roles[key],
			"%s %s: the craft model is %s by game id and by stem" % [g, kind, roles[key]])


# 4. Effects assets: munition bodies, the pilot layer registry.
func _effects() -> void:
	var kits: Dictionary = WEAP.munition_kits()
	check(not kits.is_empty(), "the munition kits are found")
	for fac in kits:
		check(not FactionIds.is_legacy(str(fac)), "munition kits are keyed by game id (%s)" % fac)
		for lk in kits[fac]:
			var p: String = WEAP.munition_path(fac, lk)
			check(p == WEAP.munition_path(FactionIds.stem(fac), lk) and p.get_file().begins_with(FactionIds.stem(fac) + "_")
				and ResourceLoader.exists(p), "%s %s: the munition file keeps its stem name (%s)" % [fac, lk, p])
			check(WEAP.munition_key(fac, lk) == WEAP.munition_key(FactionIds.stem(fac), lk), "%s %s: one munition cache key" % [fac, lk])
	var reg = JSON.parse_string(FileAccess.get_file_as_string("res://fx/atlases/layer_pilots/registry.json"))
	var events: Dictionary = reg.get("events", {}) if reg is Dictionary else {}
	check(not events.is_empty(), "the pilot registry loads")
	for key in events:
		var raw := str(events[key].get("faction", ""))
		if raw == "":
			continue
		check(PILOT.event(key).get("faction", "") == FactionIds.canon(raw), "pilot %s: the registry's %s reads as the game id" % [key, raw])


# 5. Sound and music: cue variants and the weapon body sets are keyed by stem; both spellings play the same thing.
func _sound() -> void:
	var s := Sfx.new()
	root.add_child(s)
	var mp := Music.new()
	root.add_child(mp)
	await process_frame
	var engine: Dictionary = s.cues.get("engine", {}).get("variants", {})
	for g in GAME:
		var st: String = STEM[g]
		check(engine.has(st) and engine.has("craft." + st), "%s: the engine cues hold the %s ship and craft loops" % [g, st])
		check(Mix.body_set("gun_shell", "", g) == Mix.body_set("gun_shell", "", st), "%s: one weapon body set" % g)
		var pv: String = mp.faction_preview_id(g)
		check(pv != "" and pv == mp.faction_preview_id(st), "%s: the faction preview is %s by either id" % [g, pv])
	var named := 0
	for cue in s.cues:
		for v in s.cues[cue].get("variants", {}):
			var vs := str(v)
			if not vs.contains(".") or vs.begins_with("craft."):
				continue
			var st := vs.get_slice(".", 0)
			var wid := vs.get_slice(".", 1)
			if FactionIds.canon(st) == st and not GAME.has(st):
				continue
			named += 1
			check(s.weapon_variant(cue, FactionIds.canon(st), wid) == vs and s.weapon_variant(cue, st, wid) == vs,
				"%s: the weapon variant %s is picked by game id and by stem" % [cue, vs])
	check(named > 0, "cues.json names weapon variants by stem")
	s.queue_free()
	mp.queue_free()
	await process_frame


# 6. Portraits and crests.
func _portraits() -> void:
	for g in GAME:
		var s: String = STEM[g]
		var pool: Array = Portraits.captain_pool(g)
		check(not pool.is_empty() and pool == Portraits.captain_pool(s), "%s: the captain portrait pool matches (%d)" % [g, pool.size()])
		var ids: Array = Portraits.hunter_ids(g)
		check(not ids.is_empty() and ids == Portraits.hunter_ids(s), "%s: the Hunter portraits match (%d)" % [g, ids.size()])
		check(Portraits.faction_crest(g) != null and Portraits.faction_crest(g) == Portraits.faction_crest(s), "%s: one faction crest" % g)
		check(MapCrest.faction_texture(g) != null and MapCrest.faction_texture(g) == MapCrest.faction_texture(s), "%s: one map crest" % g)
		check(CareerCrest.logo(g) != null and CareerCrest.logo(g) == CareerCrest.logo(s), "%s: one career crest" % g)


# 7. Faction scrap and wreck pieces live under world/wreckage/<stem>/.
func _wrecks() -> void:
	for g in GAME:
		var s: String = STEM[g]
		var paths: Array = LIVING.faction_wreck_paths(g)
		check(not paths.is_empty() and paths == LIVING.faction_wreck_paths(s), "%s: the wreck pieces match by either id" % g)
		for p in paths:
			check(str(p).contains("/wreckage/%s/" % s) and ResourceLoader.exists(p), "%s: %s exists under its stem folder" % [g, p])


# 8. Seeds and cache keys hash the stem, so the same run, map and battle draw the same as before the rename.
func _seeds() -> void:
	for g in GAME:
		var s: String = STEM[g]
		var tex_g := A4P.burn_texture(g, 0.5, [0.2, 0.2, 0.2], 0.1) as NoiseTexture2D
		var tex_s := A4P.burn_texture(s, 0.5, [0.2, 0.2, 0.2], 0.1) as NoiseTexture2D
		check(tex_g != null and tex_s != null and tex_g.noise.seed == tex_s.noise.seed and tex_g.noise.seed == hash(s) & 0xffff,
			"%s: the scorch pattern seeds from the stem" % g)
		var biome := {"rock": "stone", "planet": "rocky"}
		var sky_g: Dictionary = SKY.setting(biome, g, "open", false, 7)
		var sky_s: Dictionary = SKY.setting(biome, s, "open", false, 7)
		check(sky_g["seed"] == sky_s["seed"] and _without_fac(sky_g) == _without_fac(sky_s), "%s: the sky setting matches (seed %d)" % [g, sky_g["seed"]])
		var map := {"fac": g, "biome": biome, "cols": [[{"type": "battle"}], [{"type": "elite"}]]}
		var map_s := map.duplicate(true)
		map_s["fac"] = s
		check(_without_fac(WORLD.sector_setting({"sector": 2, "map": map})) == _without_fac(WORLD.sector_setting({"sector": 2, "map": map_s})),
			"%s: the sector's anchor planet matches" % g)
		check(DEATH._cut_key({"faction": g, "surfs": []}) == DEATH._cut_key({"faction": s, "surfs": []})
			and DEATH._cut_key({"faction": g, "surfs": []})["faction"] == s, "%s: the death cut disk key holds the stem" % g)
		var run := {"t0": 1795057381, "fac": g, "admiral": "vex"}
		check(Campaign._run_identity(run) == "1795057381|%s|vex" % s and Campaign._run_identity(run) == Campaign._run_identity({"t0": 1795057381, "fac": s, "admiral": "vex"}),
			"%s: the run identity (META.lastVictoryReward) keeps the stem" % g)
	var c = Campaign.new()
	check(c.load_tables() == "", "the campaign tables load")
	c.RUN = {"fac": "sunward", "sector": 1}   # no fleet: every Hunter kit fits (a legacy summary)
	for g in GAME:
		var hunter: Dictionary = c.newHunter(g)
		check(str(hunter.get("portrait", "")).begins_with("nem_%s_" % STEM[g]) and hunter.get("fac") == g,
			"%s: a new Hunter keeps the game id and a stem portrait (%s)" % [g, hunter.get("portrait", "")])
	for g in GAME:
		if g == "chorus" and not FileAccess.file_exists("res://story/data/arcs/chorus.json"):
			continue
		var a = Arc.new()
		var a2 = Arc.new()
		check(a.load_arc(g) and a2.load_arc(STEM[g]), "%s: the arc file loads by game id and by %s" % [g, STEM[g]])
		var card: Dictionary = a.render(1, {"seed": 3, "variant": "A", "flags": {}, "seen": {}})
		check(str(card.get("id", "")).begins_with("arc_%s_1" % STEM[g]) and card.get("id") == a2.render(1, {"seed": 3, "variant": "A", "flags": {}, "seen": {}}).get("id"),
			"%s: arc beat ids keep the stem (%s)" % [g, card.get("id", "")])


# A sky setting echoes the faction it was given (for its log line); everything drawn from it must match.
static func _without_fac(d: Dictionary) -> Dictionary:
	var out := d.duplicate(true)
	out.erase("fac")
	return out


# 9. Salts and saved memory ids: the rival's anti-repeat memory and the battle voice's pools keep the stem.
func _salts() -> void:
	var r = Rival.new()
	for g in GAME:
		var spoken_g := {}
		var spoken_s := {}
		var pick_g: String = r._pick(["a", "b", "c", "d"], {"name": "Talos", "fac": g}, "open", 11, spoken_g)
		var pick_s: String = r._pick(["a", "b", "c", "d"], {"name": "Talos", "fac": STEM[g]}, "open", 11, spoken_s)
		check(pick_g == pick_s and spoken_g.has("nem:%s:open" % STEM[g]) and spoken_g == spoken_s, "%s: the rival memory id keeps the stem" % g)
	# Instance-bound salts, pinned at the source line that builds them.
	var pins := {
		"res://story/battle_voice.gd": ["\"sit:%s:%s:%s\" % [cat, FactionIds.stem(fac), FactionIds.stem(key)]",
			"var sf := FactionIds.stem(fac)", "\"vs|%s|%d\" % [FactionIds.stem(efac), seed_val]"],
		"res://story/rival.gd": ["\"|vs|\" + FactionIds.stem(pfac) + \"|\""],
		"res://ui/campaign/map3d.gd": ["str(C.RUN[\"sector\"]) + \"|\" + FactionIds.stem(m.get(\"fac\")) + \"|\"",
			"str(C.RUN[\"sector\"]) + \"|\" + FactionIds.stem(fac) + \"|\""],
		"res://world/world.gd": ["hash(str(view.get(\"round\", 0)) + FactionIds.stem(fac))"],
		"res://render/ship_view.gd": ["hash(\"jet|\" + str(u.get(\"id\", FactionIds.stem(fac))))", "code = FactionIds.stem(fac) + \"|\" + squad_kind"],
		"res://world/hull_debris.gd": ["\"faction\": FactionIds.stem(faction)"],
		"res://campaign/campaign.gd": ["\"arc_\" + FactionIds.stem(RUN[\"fac\"]) + \"_\""],
	}
	for path in pins:
		var src := FileAccess.get_file_as_string(path)
		for line in pins[path]:
			check(src.contains(line), "%s builds its salt from the stem: %s" % [path.get_file(), line])
