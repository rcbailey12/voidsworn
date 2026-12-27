extends RefCounted
## VC-A. Only the bank can buy an unlock. Stripes show earnings which settle at run end.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")


# Preserve table order and the exact debrief row shape, including ties. The track also needs
# purchases already made and the locked steps which cannot yet be offered.
static func offers(C, include_locked_and_owned := false) -> Array:
	var rows := []
	var add := func(u: Dictionary, tab: String, owned: bool, needs := ""):
		var row := {"n": u.n, "cost": u.cost, "tab": tab}
		if tab == "admiral": row["fac"] = u.get("fac", "sunward")
		if include_locked_and_owned:
			row.merge({"owned": owned, "needs": needs, "order": rows.size()})
		elif owned or needs != "":
			return
		rows.append(row)
	for id in C.LEGACY:
		var u: Dictionary = C.LEGACY[id]
		var missing: bool = C.jt(u.get("req")) and not C.jt(C.META.unlocked.get(u.req))
		add.call(u, "legacy", C.legacyHullOn(id), C.LEGACY[u.req].n if missing else "")
	for id in C.HULL_VARIANTS:
		var u: Dictionary = C.HULL_VARIANTS[id]
		if not C.jt(u.get("arc")): add.call(u, "variants", C.variantOwned(id))
	for id in C.ADMIRALS:
		var u: Dictionary = C.ADMIRALS[id]
		if float(C.z0(u.get("cost"))) > 0: add.call(u, "admiral", C.admiralOwned(id))
	return rows


static func facts(C) -> Dictionary:
	var active: bool = C.RUN != null and not C.jt(C.RUN.get("over"))
	var banked := float(C.z0(C.META.get("renown")))
	var pending := 0.0
	var id: String = C.RUN.admiral if C.RUN != null else C.picked_admiral
	var line: Dictionary = C.inheritanceLine(id)
	line.pending = 0.0
	if active:
		pending = C.jsround(C.runRenown() * (1.0 + 0.1 * C.heatLevel(C.RUN.get("heat"))))
		var s: Dictionary = C.RUN.stats
		line.pending = (float(s["battles"]) - float(s["elites"]) - float(s["bosses"])) + float(s["elites"]) * 2.0 + float(s["bosses"]) * 5.0
	line.admiral = C.ADMIRALS[id].n
	line.credit = clampf(line.pending, 0, maxf(0, C.masteryXPCap(id) - line.xp))
	line.gated = line.level >= C.CAPSTONE_LEVEL and not line.hasCap
	line.goal = "Choose a capstone" if line.gated else "Fully mastered"
	if line.next != null: line.goal = C.masteryPerk(line.level + 1).n
	var rows := offers(C, true)
	rows.sort_custom(func(a, b): return a.order < b.order if a.cost == b.cost else a.cost < b.cost)
	var owned := {}
	var nodes := []
	for row in rows:
		if row.owned:
			row.state = "owned"
			row.tip = "You own this unlock."
			owned = row
		elif nodes.size() < 3:
			if row.needs != "":
				row.state = "locked"
				row.tip = "Unlock %s first." % row.needs
			elif banked >= row.cost:
				row.state = "open"
				row.tip = "You can unlock this now."
			elif banked + pending >= row.cost:
				row.state = "soon"
				row.tip = "Enough when this run ends."
			else:
				row.state = "locked"
				row.tip = "You need %s more banked Renown." % C.numstr(row.cost - banked)
			nodes.append(row)
	var all_owned := nodes.is_empty()
	if not all_owned and not owned.is_empty(): nodes.push_front(owned)
	var tip := "%s Renown to spend." % C.numstr(banked)
	if active:
		tip = "%s Renown is banked. This run has earned %s so far. It is paid when the run ends." % [C.numstr(banked), C.numstr(pending)]
	return {"banked": banked, "pending": pending, "nodes": nodes, "all_owned": all_owned, "tip": tip, "line": line}


static func build(ui, C, on_victory: bool) -> Control:
	var f := facts(C)
	var k: float = ui.k
	var well := T3.recess(PanelContainer.new(), k)
	well.name = "UnlockTrack"
	var stack: VBoxContainer = ui.vbox(6)
	well.add_child(stack)
	var money: HBoxContainer = ui.hbox(14)
	money.tooltip_text = f.tip
	stack.add_child(money)
	# Progression already counts the spendable balance in its header.
	var balance: String = C.numstr(f.banked) if on_victory else ""
	money.add_child(T3.stat_pill(balance, "banked" if on_victory else "Renown track", &"money", "renown", k, f.tip))
	if f.all_owned:
		var done := Kit.label("Every unlock owned", 18, k, GS.VERD, GS.sheet_medium())
		done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		money.add_child(done)
	else:
		money.add_child(Rail.new(k, f.banked, f.pending, f.nodes.back().cost, &"money"))
		var steps: HBoxContainer = ui.hbox(16)
		steps.name = "UnlockNodes"
		stack.add_child(steps)
		for node in f.nodes: steps.add_child(_step(ui, node))
	if f.pending > 0: _gain(ui, money, C.numstr(f.pending), &"money")
	_lineage(ui, C, stack, f.line)
	return well


static func _step(ui, node: Dictionary) -> HBoxContainer:
	var step: HBoxContainer = ui.hbox(5)
	step.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	step.tooltip_text = node.tip
	var icon := TextureRect.new()
	var state: String = node.state
	var ink := T3.colour({"owned": &"good", "open": &"money", "soon": &"money", "locked": &"text_dim"}[state])
	icon.texture = Keel.glyph({"owned": "check", "open": "renown"}.get(state, "lock"), Kit.px(24, ui.k) <= 18)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2.ONE * Kit.px(24, ui.k)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.self_modulate = ink
	step.add_child(icon)
	if state == "soon":
		# The lock stays closed, with its own outline lit behind it.
		var glow := icon.duplicate() as TextureRect
		glow.show_behind_parent = true
		glow.self_modulate = Color(ink, 0.25)
		icon.add_child(glow)
		glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var pad := Kit.px(3, ui.k)
		glow.grow_horizontal = Control.GROW_DIRECTION_BOTH
		glow.grow_vertical = Control.GROW_DIRECTION_BOTH
		glow.custom_minimum_size = icon.custom_minimum_size + Vector2.ONE * pad * 2
	if state != "owned":
		var cost := Kit.label(str(int(node.cost)), 17, ui.k, ink, GS.num(), false)
		cost.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		step.add_child(cost)
		if state == "soon":
			cost.custom_minimum_size.y = Kit.px(26, ui.k)
			cost.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			var key := Rail.new(ui.k, 0, 1, 1, &"money")
			key.custom_minimum_size = Vector2(0, Kit.px(3, ui.k))
			cost.add_child(key)
			key.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	var label := Kit.label(node.n, 17, ui.k, T3.colour(&"text" if state in ["soon", "open"] else &"text_quiet"), GS.sheet_medium(), true, 110)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	step.add_child(label)
	return step


static func _lineage(ui, C, stack: VBoxContainer, line: Dictionary) -> void:
	var k: float = ui.k
	var row: HBoxContainer = ui.hbox(14)
	row.name = "LineageLane"
	stack.add_child(row)
	var tip := "%s has %s mastery XP." % [line.admiral, C.numstr(line.xp)]
	if line.credit > 0: tip += " This run adds %s XP when it ends." % C.numstr(line.credit)
	if line.gated: tip += " Choose a capstone in Admiral mastery to earn more XP."
	elif C.inheritanceNextIsCap(line): tip += " Capstone mastery %d grants %s at %s XP." % [line.capLevel + 1, line.goal, C.numstr(line.capNext)]
	elif line.next != null: tip += " Level %d grants %s." % [line.level + 1, line.goal]
	else: tip += " This admiral has reached full mastery."
	row.tooltip_text = tip
	row.add_child(T3.icon_chip("xp_award", str(line.level), "Lineage", &"good", k, tip))
	row.add_child(Kit.label(line.admiral, 18, k, GS.TEXT, GS.sheet_medium(), true, 240))
	var xp: String = C.numstr(line.xp)
	if line.next != null:
		row.add_child(Rail.new(k, line.xp, line.credit, line.next, &"progress"))
		xp += "/" + C.numstr(line.next)
	else:
		var goal := Kit.label(line.goal, 17, k, GS.VERD, GS.sheet_medium())
		goal.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		goal.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(goal)
	row.add_child(Kit.label(xp + " XP", 17, k, GS.TEXT, GS.num(), false))
	if line.credit > 0: _gain(ui, row, C.numstr(line.credit), &"progress")


static func _gain(ui, row: HBoxContainer, amount: String, tone: StringName) -> void:
	var group: HBoxContainer = ui.hbox(5)
	group.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(group)
	var key := Rail.new(ui.k, 0, 1, 1, tone)
	key.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	key.custom_minimum_size.x = Kit.px(22, ui.k)
	group.add_child(key)
	group.add_child(Kit.label("+" + amount, 18, ui.k, T3.colour(tone), GS.num(), false))
	group.add_child(Kit.label("this run", 17, ui.k, GS.TEXT2, GS.sheet_body(), false))


class Rail extends Gauge:
	var ink: Color
	var bank: float
	var total: float

	func _init(scale_k: float, paid: float, earned: float, goal: float, tone: StringName) -> void:
		super()  # Gauge sets MOUSE_FILTER_IGNORE so the whole bar shows the row's tooltip.
		setup(scale_k, {}, Vector2(80, 12))
		ink = T3.colour(tone)
		bank = clampf(paid / goal, 0, 1)
		total = clampf((paid + earned) / goal, bank, 1)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER

	func pieces() -> Array:
		var out := []
		var box := Rect2(Vector2.ZERO, size)
		_add(out, "track", T3.colour(&"track"), _corners(box), box, null)
		var end := roundf(size.x * bank)
		if end > 0:
			_add(out, "bank", ink.darkened(0.38), _corners(Rect2(0, 0, end, size.y)), box, null)
		var width := roundf(size.x * total) - end
		if width > 0:
			# Use the same broad stripe mask as the fleet row, tinted to this lane.
			var strip := Rect2(end, 0, width, size.y)
			var stripes := []
			_add_stripes(stripes, "gone", _corners(strip), strip, box, null)
			for piece in stripes:
				var ground: bool = piece.kind == "gone"
				piece.kind = "pending" if ground else "stripe"
				piece.col = ink.darkened(0.68) if ground else Color(ink, piece.col.a)
				out.append(piece)
		return out
