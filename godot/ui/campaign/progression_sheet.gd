extends RefCounted
## Issue 4876: Progression as three calm pillars in the Settings rhythm, one fact to a hairline row. Armory spends Renown,
## Doctrine shows admirals, cores and Threat, Triumphs reads the career. Prices come from the campaign, records from career.gd.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const UnlockTrack := preload("res://ui/campaign/unlock_track.gd")
const CaptainFace := preload("res://ui/captain_face.gd")
const Career := preload("res://story/career.gd")
const HT := preload("res://render/hull_table.gd")
const TABS := [["variants", "Armory"], ["mastery", "Doctrine"], ["fallen", "Triumphs"]]
const PILLAR := {"legacy": "variants", "favour": "mastery", "heat": "mastery"}   # the older routes, and the tab each one opens
const SEALS := [[0, "Bronze", "#cf8f50"], [3, "Silver", "#c9d3e0"], [6, "Gold", "#ecc34d"], [9, "Crown", "#d3a6ff"]]
const HEX := '<svg xmlns="http://www.w3.org/2000/svg" width="28" height="28"><path d="M14 1.5L24.8 7.7V20.3L14 26.5L3.2 20.3V7.7Z" fill="#%s" stroke="#%s" stroke-width="1.6"/><path d="%s" fill="#%s"/></svg>'

static func build(ui) -> Control:
	var C = ui.C
	var career = ui._story().career if ui._story() != null else Career.new()
	var pillar: String = PILLAR.get(C.prog_tab, C.prog_tab)
	var sold_out: bool = UnlockTrack.facts(C).all_owned
	var page: Control = _put(ui.vbox(14), [_header(ui, career, pillar, not sold_out and not C.playtestAll() and pillar != "fallen")])
	# With nothing left to buy the track is gone, except as the answer to the debrief's Spend Renown key.
	if pillar == "variants" and (not sold_out or (C.prog_tab == "legacy" and not C.playtestAll())): page.add_child(UnlockTrack.build(ui, C, false))
	for pair in {"variants": [[_legacy, _variants]], "mastery": [[_admirals, _cores]], "fallen": [[_next_triumph, _last_fleet], [_factions, _records]]}[pillar]:
		var trough: bool = pair[0] == _next_triumph
		var row: Control = ui.flow()   # campaign_ui's _regrid turns a pair into two equal columns
		for fill in pair:
			var column: Control = ui.vbox(6 if trough else 0)
			fill.call(ui, column, career)
			row.add_child(_put(T3.recess(PanelContainer.new(), ui.k), [column]) if trough else column)
		page.add_child(row)
	return page

# The page's one finishing action. Not shown over a run in progress or on the way back to the debrief.
static func next_run(ui) -> Button:
	return null if ui._end_return or ui.C.RUN != null else Kit.button("Prepare Next Run", ui.k, "cta", func(): ui._campaign_action("newRunScreen"))

static func _header(ui, career, pillar: String, spend: bool) -> Control:
	var C = ui.C; var st: Dictionary = C.META.stats; var renown := float(C.z0(C.META.get("renown")))
	var title: Label = ui._plain("PROGRESSION", "Progression", "title", GS.TEXT, Kit.head_font()); title.autowrap_mode = TextServer.AUTOWRAP_OFF
	var line: Control = _put(ui.flow(12), [title])
	var bar := T3.tab_slide(line, ui.k)
	for t in TABS:
		var tab := Kit.link(t[1], ui.k, func(): ui._campaign_action("progTab", t[0]), 20)
		ui.press_tag(tab, "progTab", t[0])
		tab.custom_minimum_size = Vector2(ui.px(116), ui.px(40)); tab.size_flags_vertical = Control.SIZE_SHRINK_END
		line.add_child(tab)
		if t[0] == pillar: tab.add_theme_color_override("font_color", GS.TEXT); bar.to(tab); tab.set_meta("t3_picked", true)   # it also takes the focus
	var best: int = C.RUN_FACTIONS.map(func(f): return _best(C, career, f)).max()
	var stats := [["Runs", C.numstr(st.runs), &"text"], ["Victories", C.numstr(st.wins), &"good"], ["Best Threat", "T%d" % best if best >= 0 else "None", &"money"]]
	if spend: stats = [stats[0], ["Deepest sector", C.numstr(C.z0(st.get("best"))), &"text"], stats[1], ["Renown", C.numstr(renown), &"money"]]
	var group: HBoxContainer = ui.hbox(26); group.size_flags_horizontal = Control.SIZE_EXPAND_FILL; group.alignment = BoxContainer.ALIGNMENT_END
	for s in stats:
		var figure: Label = ui._plain(s[1], "Progression", "value", T3.colour(s[2]), GS.num_bold())
		var caption := _say(ui, s[0], &"text_quiet", false)
		for l in [figure, caption]: l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		if s[0] == "Renown":   # a fixed five digit column, so the head never moves while it counts
			figure.custom_minimum_size.x = ceilf(GS.num_bold().get_string_size("88888", HORIZONTAL_ALIGNMENT_LEFT, -1, figure.get_theme_font_size("font_size")).x)
			T3.roll(figure, ui._figures, "renown", renown, C.numstr)
		group.add_child(_put(ui.vbox(0), [figure, caption]))
	var head: Control = _put(ui.vbox(8), [_put(line, [group]), T3.tick_divider(ui.k)])
	head.name = "ProgressionTabs"; return head

# ---------------------------------------------------------------- Armory
static func _legacy(ui, column: Control, _career) -> void:
	var C = ui.C
	var dry: bool = not C.playtestAll() or C.LEGACY.keys().all(C.legacyHullOn)   # the header has the balance, or nothing here wants it
	_section(ui, column, "Legacy upgrades", "" if dry else C.numstr(C.z0(C.META.get("renown"))) + " Renown to spend", &"money")
	for id in C.LEGACY:
		var u: Dictionary = C.LEGACY[id]
		var needs: String = " Needs %s first." % C.LEGACY[u.req].n if C.jt(u.get("req")) and not C.jt(C.META.unlocked.get(u.req)) else ""
		_offer(ui, column, u, "buyLegacy", id, "Unlocked" if C.legacyHullOn(id) else "", needs, "%s: %s" % [u.group, u.d])
	_fold(ui, column, "How renown works", ["Renown comes from every run: battles, elites, flagships and sectors reached, plus 10% per Threat level.",
		"Earn 2 per win, 4 extra per elite, 15 extra per flagship, 1 per 4 kills, and 5 per sector reached after the first.",
		"A variant sits beside the standard hull whenever that hull is in stock."])

static func _variants(ui, column: Control, _career) -> void:
	var C = ui.C
	var ids: Array = C.HULL_VARIANTS.keys()
	_section(ui, column, "Hull variants", "%d/%d" % [ids.filter(C.variantOwned).size(), ids.size()])
	var facts := func(h): return "\n%s: %s Guns: %s." % [h.n, ui._hull_facts(h, h.hp, h.sh, h.sp), ", ".join(h.w.map(func(w): return "%s (%s)" % [C.W_[w[0]].n, C.ARC_NAME[w[1]]]))]
	for f in C.favFirst():
		_faction(ui, column, f)
		for id in ids.filter(func(x): return C.HULLS[C.HULL_VARIANTS[x].base].fac == f):
			var u: Dictionary = C.HULL_VARIANTS[id]
			var needs: String = " Finish %s story to unlock it." % _the(C, u.arc) if C.jt(u.get("arc")) else ""
			_offer(ui, column, u, "buyVariant", id, "In your shipyards" if C.variantOwned(id) else "", needs, u.d + facts.call(C.HULLS[id]) + facts.call(C.HULLS[u.base]))

# One thing Renown can buy. It explains itself while there is still a choice to make, and rests on its name once it is owned.
static func _offer(ui, column: Control, u: Dictionary, act: String, id: String, owned: String, needs: String, tip: String) -> void:
	var side: Control = _say(ui, owned, &"good", false) if owned != "" else _icon(ui, "lock", &"text_dim") if needs != "" else ui.abtn("Unlock for %s Renown" % ui.C.numstr(u.cost), act, id, false, true, [[act, id, int(ui.C.META.renown >= u.cost)]])
	_row(ui, column, u.n, "" if owned != "" else u.d + needs, side).tooltip_text = tip

# ---------------------------------------------------------------- Doctrine
static func _admirals(ui, column: Control, _career) -> void:
	var C = ui.C
	_section(ui, column, "Admiral mastery")
	_fold(ui, column, "What mastery grants", range(1, C.MASTERY_PERKS.size()).map(func(i): return "Level %d at %s XP: %s. %s" % [i, C.numstr(C.LINEAGE_XP[i]), C.MASTERY_PERKS[i].n, C.MASTERY_PERKS[i].d])
		+ [ui._capstone_steps_line(), "Earn 1 XP per battle won, 2 per elite, 5 per flagship and 10 for victory. A combat defeat pays at least 2 XP. %s." % ui._bench_line("")])
	for f in C.favFirst():
		_faction(ui, column, f)
		for id in C.ADMIRALS.keys().filter(func(x): return C.or_(C.ADMIRALS[x].get("fac"), "sunward") == f):
			var m: Dictionary = ui._mastery_state(id)   # f is 1.0 with no next level to fill: at the capstone choice and at the top
			var tree: Button = Kit.link("View lineage tree", ui.k, func(): ui._campaign_action("lineage", id), 17) if C.LINEAGE_TREES.has(id) else null
			if tree != null: ui.press_tag(tree, "lineage", id)
			_row(ui, column, C.ADMIRALS[id].n, "%s. %s" % [C.ADMIRALS[id].doc, m.right.left(1).to_upper() + m.right.substr(1)], _put(_gauge(ui, (m.done + fmod(m.f, 1.0)) / m.cells, "%d/%d" % [m.done, m.cells]), [tree]))

static func _cores(ui, column: Control, _career) -> void:
	var C = ui.C
	_section(ui, column, "Core sync")
	for id in C.PATRONS:
		var core: Dictionary = C.PATRONS[id]
		var tier: int = C.favourTier(id); var at: float = C.favourOf(id)
		var goal: float = C.FAVOUR_TIERS[mini(tier + 1, C.FAVOUR_TIERS.size() - 1)].at
		_row(ui, column, core.n, "%s. %s" % [C.FAVOUR_TIERS[tier].n, core.theme], _gauge(ui, at / goal, C.numstr(at) + ("/" + C.numstr(goal) if at < goal else "")), _block(ui, Color(core.col), 4, 22))
	_fold(ui, column, "What sync grants", ["Every protocol you take raises your sync with that core (rare protocols count double, epic triple)."]
		+ C.FAVOUR_TIERS.slice(1).map(func(t): return "%s at %s: %s" % [t.n, C.numstr(t.at), t.d]))
	_section(ui, column, "Threat modifiers", "Optional, +10% Renown a level" if C.heatUnlocked() else "Opens after your first run")
	for id in C.HEAT: _row(ui, column, C.HEAT[id].n, C.HEAT[id].d, _say(ui, "+" + C.numstr(C.HEAT[id].w), &"money", false, GS.num()))

# ---------------------------------------------------------------- Triumphs
# The next thing to win: the last winner's next Threat seal, then a feat it still misses, then the other factions in order.
static func _next(C, career) -> Dictionary:
	var first: String = _wins(C, career)[0].fac if not _wins(C, career).is_empty() else C.favFirst()[0]
	for f in [first] + C.RUN_FACTIONS.filter(func(x): return x != first):
		for seal in SEALS:
			if _best(C, career, f) < seal[0]: return {"fac": f, "n": "Beat Threat %d" % seal[0] if seal[0] > 0 else "Win a run", "d": seal[1] + " Seal", "seal": seal}
		for feat in _feats(career, f):
			if not career.P.medals.has(feat.id): return {"fac": f, "n": feat.n, "d": feat.d, "seal": SEALS[3]}
	return {"fac": first, "n": "All Seals Claimed", "d": "Every Threat seal and every faction feat is yours.", "seal": SEALS[3], "done": true}

static func _next_triumph(ui, column: Control, career) -> void:
	var goal := _next(ui.C, career)
	_section(ui, column, "Next triumph", "" if goal.has("done") else ui.C.FACTIONS[goal.fac].n)
	var words: Control = _put(ui.vbox(0), [Kit.label(goal.n, 24, ui.k, GS.TEXT, GS.sheet_medium(), true, 220), _say(ui, goal.d)])
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var best := _best(ui.C, career, goal.fac)
	var step := func(s): return T3.stat_pill("T%d" % s[0], "", &"good", "check", ui.k) if best >= s[0] else T3.stat_pill("T%d" % s[0], "next" if s == goal.seal else "", &"warn" if s == goal.seal else &"neutral", "", ui.k)
	_put(column, [_put(ui.hbox(16), [_seal(ui, goal.seal, true, 54), words]), _put(ui.hbox(8), SEALS.map(step))])

static func _last_fleet(ui, column: Control, career) -> void:
	var C = ui.C
	var run: Dictionary = (_wins(C, career) + [{}])[0]
	var build: Dictionary = Career.build_of(run)
	_section(ui, column, "Last winning fleet", "Threat %d clear" % build.heat.score if build.v > 0 else "", &"good")
	if run.is_empty(): column.add_child(_say(ui, "No winning fleet on record." if C.META.stats.wins > 0 else "No winning fleet yet. Win a run and its fleet is kept here.")); return
	var lead: String = run.flagship if run.flagship != "" else run.title_name
	var escorts := {}; var outlines: Control = ui.flow(10)
	for ship in build.fleet.filter(func(x): return x.get("survived") and C.HULLS.has(x.get("hull"))):
		var hull: Dictionary = C.HULLS[ship.hull]
		var flag: bool = ship.get("name") == run.flagship
		if flag: lead += " Mk " + C.roman(ship.get("mk", 1))
		else: escorts[hull.n] = escorts.get(hull.n, 0) + 1
		outlines.add_child(_picture(ui, Kit.silhouette(HT.code_for(hull.fac, hull.cls)), 112 if flag else 72, 30, GS.TEXT if flag else GS.TEXT2))
	for n in escorts: lead += " + " + ("%dx " % escorts[n] if escorts[n] > 1 else "") + T3.title_case(n)
	var facts: Control = _put(ui.hbox(12), [Kit.label(C.FACTIONS[run.fac].n, 17, ui.k, Kit.faction_accent(run.fac), GS.sheet_medium())])
	if C.BOONS.has(build.top_boon.get("id")): facts.add_child(T3.stat_pill("", C.BOONS[build.top_boon.id].n, &"neutral", "nova", ui.k, "Triggered %d time%s in the run." % [build.top_boon.get("count", 0), "" if build.top_boon.get("count", 0) == 1 else "s"]))
	if build.v == 0: facts.add_child(_say(ui, "Won before fleets were recorded."))
	_put(column, [Kit.label(lead, 22, ui.k, GS.TEXT, GS.sheet_medium(), true, 260), outlines, facts])

static func _factions(ui, column: Control, career) -> void:
	var C = ui.C; var next: String = _next(C, career).fac
	_section(ui, column, "6-faction mastery", "Threat seals and feats")
	for f in C.RUN_FACTIONS:
		var top := _best(C, career, f)
		var won := ["standard", "veteran"].filter(func(x): return career.best_threat("facs", f, x) >= 0).map(func(x): return "%s Threat %d" % [x.capitalize(), career.best_threat("facs", f, x)])
		if won.is_empty(): won = ["Threat %d won" % top if top >= 0 else "Not won yet"]
		var has := func(x): return career.P.medals.has(x.id)
		var feats := _feats(career, f); var have := feats.filter(has).size()
		var side: Control = _put(ui.hbox(6), SEALS.map(func(s): return _seal(ui, s, top >= s[0], 26)) + [_block(ui, Color.TRANSPARENT, 4, 4)]
			+ feats.map(func(x): return _block(ui, T3.colour(&"good" if has.call(x) else &"edge"), 20, 8, "%s: %s" % [x.n, x.d]))
			+ [_say(ui, "%d/3" % have, &"good" if have > 0 else &"text_dim", false, GS.num())])
		_row(ui, column, C.FACTIONS[f].n, ", ".join(won), side, _block(ui, Kit.faction_accent(f), 4, 22), Kit.faction_accent(f) if f == next else Color.TRANSPARENT)
	var legend := SEALS.map(func(s): return _put(ui.hbox(6), [_seal(ui, s, true, 20), _say(ui, "%s T%d" % [s[1], s[0]], &"text_dim", false)]))
	_put(column, [_block(ui, Color.TRANSPARENT, 1, 12), _put(ui.flow(12), legend)])

static func _records(ui, column: Control, career) -> void:
	var C = ui.C; var goal := _next(C, career); var medals: Dictionary = career.P.medals
	var core: String = C.PATRONS.keys().reduce(func(a, b): return b if C.favourOf(b) > C.favourOf(a) else a)
	var full: int = C.FAVOUR_TIERS.back().at; var won: int = C.RUN_FACTIONS.filter(func(f): return _best(C, career, f) >= 0).size()
	var rows := [["First Hollow Sun clear", mini(1, won), 1], ["Clear a sector without losing a ship", int(medals.has("unbroken")), 1],
		[goal.n if goal.has("done") else "%s with %s" % [goal.n, _the(C, goal.fac)], int(goal.has("done")), 1],
		["Complete all 3 %s feats" % C.FACTIONS[goal.fac].n.trim_prefix("The "), _feats(career, goal.fac).filter(func(x): return medals.has(x.id)).size(), 3],
		["Win a run with every faction", won, 6], ["Reach full sync with " + C.PATRONS[core].short, mini(full, int(C.favourOf(core))), full]]
	_section(ui, column, "Triumph checklist", "%d/%d" % [rows.filter(func(r): return r[1] >= r[2]).size(), rows.size()])
	for r in rows:
		var done: bool = r[1] >= r[2]
		var next: bool = r == rows[2] and not done
		var side: Control = _gauge(ui, float(r[1]) / r[2], "%d/%d" % [r[1], r[2]]) if r[2] > 1 and not done else _say(ui, "Done" if done else ("Next" if next else "Open"), &"good" if done else (&"act" if next else &"text_dim"), false)
		_row(ui, column, r[0], "", side, _icon(ui, "check", &"good") if done else _seal(ui, goal.seal, next, 22), T3.colour(&"act") if next else Color.TRANSPARENT)
	var hall := column
	_section(ui, hall, "Hall of victors & fallen", "Flagship records")
	for run in _wins(C, career).slice(0, 3):
		var build: Dictionary = Career.build_of(run)
		_row(ui, hall, run.flagship if run.flagship != "" else run.title_name, "Victor. " + C.FACTIONS[run.fac].n + (", led by " + run.admiral_name if run.admiral_name != "" else ""),
			_say(ui, ", ".join((["Threat %d" % build.heat.score] if build.v > 0 else []) + (["%d kills" % run.kills] if run.has("kills") else [])), &"money", false), _icon(ui, "crown", &"money", 36))
	var fallen: Array = C.META.fallen.slice(-40); fallen.reverse()
	if fallen.is_empty(): _row(ui, hall, "No captain has died yet.", "", Control.new())
	for i in fallen.size():
		if i == 5: hall = _fold(ui, column, "Earlier captains", [])
		var cap: Dictionary = fallen[i].cap
		_row(ui, hall, cap.full_name, "%s, %s. %s" % [C.rankName(cap), fallen[i].get("ship", ""), ui._fallen_loss_line(fallen[i])], _say(ui, "Fallen", &"danger", false), _picture(ui, CaptainFace.memorial(cap), 36, 36)).tooltip_text = " ".join(
			["Callsign %s." % cap.callsign if cap.get("callsign", "") != "" else "", cap.get("trait_line", "")]).strip_edges()
	if ui._story() != null: _put(column, [_block(ui, Color.TRANSPARENT, 1, 12), Kit.button("Full Career Archive", ui.k, "quiet", func(): ui._story().open_career())])

# ---------------------------------------------------------------- facts, then parts
static func _wins(C, career) -> Array:   # newest first. An older row can lack any later field
	var wins: Array = career.P.history.filter(func(r): return r.get("victory", false) and not r.get("abandoned", false) and r.fac in C.RUN_FACTIONS)
	wins.reverse(); return wins.map(func(r): return r.merged({"flagship": "", "title_name": "Winning fleet", "admiral_name": ""}))
# The highest Threat won with a faction on either setting, or -1. The campaign's own marks cover runs won before seals were kept.
static func _best(C, career, f: String) -> int:
	var old: int = int(C.z0(C.META.heatBest.get(f))) if C.or_(C.META.stats.get("wonFacs"), []).has(f) else -1
	return maxi(old, maxi(career.best_threat("facs", f, "standard"), career.best_threat("facs", f, "veteran")))
static func _feats(career, f: String) -> Array: return career.medals_data.medals.filter(func(m): return m.get("fac") == f)
static func _the(C, f: String) -> String: return "the " + C.FACTIONS[f].n.trim_prefix("The ")
static func _put(parent: Control, kids: Array) -> Control:
	for kid in kids: if kid != null: parent.add_child(kid)
	return parent
# A Settings row: a lead mark, the name over one quiet line, and the state or the order at the right.
static func _row(ui, column: Control, title: String, note: String, side: Control, lead: Control = null, glow := Color.TRANSPARENT) -> PanelContainer:
	var frame := T3.setting_row(title, side, ui.k, side.custom_minimum_size.x, null, 44)
	var words: Control = ui.vbox(0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL; words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := side.get_parent(); var label: Label = row.get_child(0)
	label.custom_minimum_size.x = minf(label.custom_minimum_size.x, ui.px(120)); label.reparent(words, false)   # or two columns outgrow a narrow window
	_put(row, [lead, _put(words, [Kit.label(note, 17, ui.k, T3.colour(&"text_dim"), GS.sheet_body(), true, 120) if note != "" else null])]).move_child(side, -1)
	var box: StyleBoxFlat = frame.get_theme_stylebox("panel")
	box.set_content_margin_all(ui.px(6)); box.draw_center = glow.a > 0.0; box.bg_color = Color(glow, 0.1)
	column.add_child(frame); return frame
static func _section(ui, column: Control, title: String, side := "", tone := &"text_quiet") -> void:
	var words := _say(ui, title.to_upper(), &"text_quiet", false)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if column.get_child_count() > 0: column.add_child(_block(ui, Color.TRANSPARENT, 1, 24))
	_put(column, [_put(ui.hbox(), [words, _say(ui, side, tone, false)]), T3.tick_divider(ui.k, T3.UTILITY, true)])
static func _faction(ui, column: Control, f: String) -> void:
	_put(column, [_block(ui, Color.TRANSPARENT, 1, 12), _put(ui.hbox(), [_block(ui, Kit.faction_accent(f), 4, 22), _say(ui, ui.C.FACTIONS[f].n)])])
static func _fold(ui, column: Control, title: String, lines: Array) -> Control:
	var box := Dialog.fold(column, title, "Progression", ui.k)
	for text in lines: Kit.append_text(box, text, "Progression", "detail", ui.k)
	return box
static func _say(ui, text: String, tone := &"text_quiet", wrap := true, face: Font = GS.sheet_medium()) -> Label:
	return Kit.label(text, 17, ui.k, T3.colour(tone), face, wrap, 220)
static func _gauge(ui, f: float, text: String) -> Control:
	var bar := T3.smooth_gauge(ui.k, f, 0.0, 10); bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return _put(ui.hbox(), [bar, _say(ui, text, &"text", false, GS.num())])
static func _block(ui, col: Color, w: float, h: float, tip := "") -> ColorRect:
	var block := ColorRect.new(); block.color = col; block.tooltip_text = tip
	block.custom_minimum_size = Vector2(ui.px(w), ui.px(h)); block.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return block
static func _picture(ui, texture: Texture2D, w: float, h: float, tint := Color.WHITE) -> TextureRect:
	var picture := TextureRect.new()
	picture.texture = texture; picture.self_modulate = tint
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.custom_minimum_size = Vector2(ui.px(w), ui.px(h)); picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return picture
static func _icon(ui, id: String, tone: StringName, side := 22.0) -> TextureRect: return _picture(ui, Keel.glyph(id, side < 24.0), side, side, T3.colour(tone))
# A Threat seal: a hex lit in its own metal once won, an empty outline until then. The last one holds a crown.
static func _seal(ui, seal: Array, won: bool, side: float) -> TextureRect:
	var ink := (Color(seal[2]) if won else T3.colour(&"edge")).to_html(false)
	var heart := "M8.5 18.5V10L11.8 13L14 9L16.2 13L19.5 10V18.5Z" if seal[0] == 9 else "M14 8.5L18.8 11.2V16.8L14 19.5L9.2 16.8V11.2Z"
	var art := Image.new(); art.load_svg_from_string(HEX % [Color(ink).darkened(0.72).to_html(false), ink, heart, ink], ui.px(side) / 28.0)
	var hex := _picture(ui, ImageTexture.create_from_image(art), side, side); hex.set_meta("seal", [seal[0], won])
	hex.tooltip_text = "%s Seal: win a run at Threat %d%s." % [seal[1], seal[0], "" if seal[0] == 9 else " or higher"]
	return hex
