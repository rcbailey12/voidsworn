extends SceneTree
## Refs #3005. Headless regression check for Debrief Large/Larger reflow on the full sheet
## and narrow-width UI overflow sweep across Progression, Lineage, Career, Help, and Shipyard.

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const HD := preload("res://ui/theme/help_diagrams.gd")

const RESOLUTIONS := [Vector2i(1920, 1080), Vector2i(1280, 1024)]
const SCALES := [1.0, 1.15, 1.3]

var c := Campaign.new()
var ui: CanvasLayer
var story: Node
var failures := 0
var reported_issues: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, msg: String) -> void:
	if ok:
		return
	failures += 1
	reported_issues.append(msg)
	printerr("FAIL: " + msg)


func settle(n := 5) -> void:
	for i in n:
		await process_frame


func _click_disclosure(host: Node, title: String) -> bool:
	for n in host.find_children("*", "Button", true, false):
		var b := n as Button
		if b.is_visible_in_tree() and (b.text == title or b.get_meta("disclosure", "") == title):
			b.pressed.emit()
			return true
	return false


func _click_all_disclosures(host: Node, title: String, limit := 2) -> int:
	var count := 0
	for n in host.find_children("*", "Button", true, false):
		var b := n as Button
		if b.is_visible_in_tree() and (b.text == title or b.get_meta("disclosure", "") == title or b.text.begins_with(title)):
			b.pressed.emit()
			count += 1
			if count >= limit:
				break
	return count


func _label_glyph_rects(l: Label) -> Array:
	var out: Array = []
	var font := l.get_theme_font("font")
	var fs := l.get_theme_font_size("font_size")
	if font == null or fs <= 0 or l.text.is_empty():
		return out
	var para := TextParagraph.new()
	para.direction = TextServer.DIRECTION_AUTO
	para.alignment = l.horizontal_alignment
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		para.width = maxf(1.0, l.size.x)
		para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	else:
		para.width = -1.0
	para.add_string(l.text, font, fs)
	var total_h := para.get_size().y
	var y := l.global_position.y
	if l.vertical_alignment == VERTICAL_ALIGNMENT_CENTER:
		y += maxf(0.0, (l.size.y - total_h) * 0.5)
	elif l.vertical_alignment == VERTICAL_ALIGNMENT_BOTTOM:
		y += maxf(0.0, l.size.y - total_h)
	for i in para.get_line_count():
		var sz := para.get_line_size(i)
		var x := l.global_position.x
		if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER:
			x += maxf(0.0, (l.size.x - sz.x) * 0.5)
		elif l.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT:
			x += maxf(0.0, l.size.x - sz.x)
		out.append(Rect2(Vector2(x, y), sz))
		y += sz.y
	return out


func _text_rect_for_button(b: Button) -> Rect2:
	var font := b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	if font == null or fs <= 0 or b.text.is_empty():
		return Rect2()
	var style := b.get_theme_stylebox("normal")
	var pad_l := style.get_margin(SIDE_LEFT) if style != null else 0.0
	var pad_r := style.get_margin(SIDE_RIGHT) if style != null else 0.0
	var inner_w := maxf(1.0, b.size.x - pad_l - pad_r)
	var para := TextParagraph.new()
	para.alignment = b.alignment
	if b.autowrap_mode != TextServer.AUTOWRAP_OFF:
		para.width = inner_w
		para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	else:
		para.width = -1.0
	para.add_string(b.text, font, fs)
	var sz := para.get_size()
	var pos := b.global_position + Vector2(pad_l, maxf(0.0, (b.size.y - sz.y) * 0.5))
	if b.alignment == HORIZONTAL_ALIGNMENT_CENTER:
		pos.x = b.global_position.x + pad_l + maxf(0.0, (inner_w - sz.x) * 0.5)
	elif b.alignment == HORIZONTAL_ALIGNMENT_RIGHT:
		pos.x = b.global_position.x + b.size.x - pad_r - sz.x
	return Rect2(pos, sz)


func _scroll_ancestor(n: Node) -> ScrollContainer:
	var p := n.get_parent()
	while p != null:
		if p is ScrollContainer:
			return p as ScrollContainer
		p = p.get_parent()
	return null


func _is_stacked_overlay_pair(a: Control, b: Control) -> bool:
	# Intentional stacked layout inside a MarginContainer (e.g., button background + content layer)
	# or ancestor/descendant nesting.
	if a.is_ancestor_of(b) or b.is_ancestor_of(a):
		return true
	var pa := a.get_parent()
	var pb := b.get_parent()
	if pa == pb and pa is MarginContainer:
		return true
	return false


func _audit_tree(host: Control, tag: String, min_scale_k: float, check_text_overlaps := true) -> void:
	if not is_instance_valid(host):
		check(false, tag + ": host is invalid")
		return
	var vp := root.get_visible_rect()
	var floor_px := UiScale.px(UiScale.MIN_TEXT, min_scale_k)
	var text_boxes: Array = []

	for node in host.find_children("*", "ScrollContainer", true, false):
		var sc := node as ScrollContainer
		if not sc.is_visible_in_tree():
			continue
		if sc.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
			var hbar := sc.get_h_scroll_bar()
			check(hbar.max_value <= sc.size.x + 2.0,
				"%s: horizontal scroll overflow in %s (max=%.1f > size=%.1f)" % [tag, sc.name, hbar.max_value, sc.size.x])
			for ch in sc.get_children():
				if ch is Control and (ch as Control).is_visible_in_tree():
					var cr := (ch as Control).get_global_rect()
					check(cr.end.x <= sc.get_global_rect().end.x + 2.0,
						"%s: scroll child %s overflows ScrollContainer right edge (%.1f > %.1f)" % [tag, ch.name, cr.end.x, sc.get_global_rect().end.x])

	for node in host.find_children("*", "Control", true, false):
		var ctrl := node as Control
		if not ctrl.is_visible_in_tree():
			continue
		var r := ctrl.get_global_rect()
		var sc := _scroll_ancestor(ctrl)
		var horiz_bounds := sc.get_global_rect() if sc != null else vp
		# A row inside a horizontal scroller (the Shipyard R6 fleet card strip, issue 3352) is reached by scrolling:
		# only its own height and wrap are checked, not where the strip has scrolled it.
		if sc != null and sc.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and sc.get_h_scroll_bar().max_value > sc.size.x + 2.0:
			continue

		if ctrl is Label:
			var l := ctrl as Label
			if l.text.strip_edges().is_empty():
				continue
			check(r.size.x > 4.0 and r.size.y > 4.0,
				"%s: zero-size Label '%s' (%s)" % [tag, l.text.left(40), str(r.size)])
			var fs := l.get_theme_font_size("font_size")
			check(fs >= floor_px - 1,
				"%s: Label font below floor (%d < %d): '%s'" % [tag, fs, floor_px, l.text.left(40)])
			check(r.position.x >= horiz_bounds.position.x - 2.0 and r.end.x <= horiz_bounds.end.x + 2.0,
				"%s: Label overflows horizontally (%.1f..%.1f vs %.1f..%.1f): '%s'" % [tag, r.position.x, r.end.x, horiz_bounds.position.x, horiz_bounds.end.x, l.text.left(50)])
			check(r.end.x <= vp.end.x + 2.0 and r.position.x >= -2.0,
				"%s: Label off viewport horizontally (%.1f..%.1f vs 0..%.1f): '%s'" % [tag, r.position.x, r.end.x, vp.end.x, l.text.left(50)])
			var min_sz := l.get_combined_minimum_size()
			check(min_sz.y <= r.size.y + 2.0,
				"%s: Label clipped vertically (min_h=%.1f > h=%.1f): '%s'" % [tag, min_sz.y, r.size.y, l.text.left(50)])
			var font := l.get_theme_font("font")
			if font != null:
				if l.autowrap_mode == TextServer.AUTOWRAP_OFF:
					if l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not l.clip_text:
						var sw := font.get_string_size(l.text, l.horizontal_alignment, -1, fs).x
						check(sw <= r.size.x + 3.0,
							"%s: unwrapped Label overflows box width (text_w=%.1f > w=%.1f): '%s'" % [tag, sw, r.size.x, l.text.left(50)])
				else:
					var longest_word := ""
					var longest_w := 0.0
					for w in l.text.replace("\n", " ").split(" ", false):
						var ww := font.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
						if ww > longest_w:
							longest_w = ww
							longest_word = w
					check(longest_w <= r.size.x + 3.0,
						"%s: Label mid-word wrap '%s' (%.1f px > box_w=%.1f) in '%s'" % [tag, longest_word, longest_w, r.size.x, l.text.left(45)])
			if check_text_overlaps:
				for gr in _label_glyph_rects(l):
					if gr.size.x > 1.0 and gr.size.y > 1.0:
						text_boxes.append({"node": l, "r": gr, "text": l.text.left(32), "sc": sc})

		elif ctrl is Button:
			var b := ctrl as Button
			if b.text.strip_edges().is_empty():
				continue
			check(r.size.x > 4.0 and r.size.y > 4.0,
				"%s: zero-size Button '%s' (%s)" % [tag, b.text.left(40), str(r.size)])
			var fs := b.get_theme_font_size("font_size")
			check(fs >= floor_px - 1,
				"%s: Button font below floor (%d < %d): '%s'" % [tag, fs, floor_px, b.text.left(40)])
			check(r.position.x >= horiz_bounds.position.x - 2.0 and r.end.x <= horiz_bounds.end.x + 2.0,
				"%s: Button overflows horizontally (%.1f..%.1f vs %.1f..%.1f): '%s'" % [tag, r.position.x, r.end.x, horiz_bounds.position.x, horiz_bounds.end.x, b.text.left(50)])
			check(r.end.x <= vp.end.x + 2.0 and r.position.x >= -2.0,
				"%s: Button off viewport horizontally (%.1f..%.1f vs 0..%.1f): '%s'" % [tag, r.position.x, r.end.x, vp.end.x, b.text.left(50)])
			var min_sz := b.get_combined_minimum_size()
			check(min_sz.y <= r.size.y + 2.0,
				"%s: Button clipped vertically (min_h=%.1f > h=%.1f): '%s'" % [tag, min_sz.y, r.size.y, b.text.left(50)])
			if b.autowrap_mode == TextServer.AUTOWRAP_OFF and b.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not b.clip_text:
				check(min_sz.x <= r.size.x + 2.0,
					"%s: Button clipped horizontally (min_w=%.1f > w=%.1f): '%s'" % [tag, min_sz.x, r.size.x, b.text.left(50)])
			if check_text_overlaps:
				var tr := _text_rect_for_button(b)
				if tr.size.x > 1.0 and tr.size.y > 1.0:
					text_boxes.append({"node": b, "r": tr, "text": b.text.left(32), "sc": sc})

		elif ctrl is RichTextLabel:
			var rtl := ctrl as RichTextLabel
			if rtl.get_parsed_text().strip_edges().is_empty():
				continue
			check(r.size.x > 4.0 and r.size.y > 4.0,
				"%s: zero-size RichTextLabel '%s'" % [tag, rtl.get_parsed_text().left(40)])
			check(r.position.x >= horiz_bounds.position.x - 2.0 and r.end.x <= horiz_bounds.end.x + 2.0,
				"%s: RichTextLabel overflows horizontally (%.1f..%.1f vs %.1f..%.1f): '%s'" % [tag, r.position.x, r.end.x, horiz_bounds.position.x, horiz_bounds.end.x, rtl.get_parsed_text().left(50)])
			if rtl.fit_content:
				var ch := float(rtl.get_content_height())
				check(ch <= r.size.y + 3.0,
					"%s: RichTextLabel clipped vertically (content_h=%.1f > h=%.1f): '%s'" % [tag, ch, r.size.y, rtl.get_parsed_text().left(50)])
			if check_text_overlaps:
				text_boxes.append({"node": rtl, "r": r, "text": rtl.get_parsed_text().strip_edges().left(32), "sc": sc})

	if check_text_overlaps:
		for i in text_boxes.size():
			var a: Dictionary = text_boxes[i]
			for j in range(i + 1, text_boxes.size()):
				var b: Dictionary = text_boxes[j]
				if a["sc"] != b["sc"]:
					continue
				if _is_stacked_overlay_pair(a["node"], b["node"]):
					continue
				if (a["r"] as Rect2).grow(-1.5).intersects((b["r"] as Rect2).grow(-1.5)):
					check(false, "%s: text overlap '%s' (%s) vs '%s' (%s)" % [tag, a["text"], str(a["r"]), b["text"], str(b["r"])])

	for node in host.find_children("*", "Container", true, false):
		var box := node as Container
		if not box.is_visible_in_tree():
			continue
		if box is MarginContainer or box is PanelContainer or box is CenterContainer:
			continue
		var kids: Array = []
		for ch in box.get_children():
			if ch is Control and (ch as Control).is_visible_in_tree():
				var cr := (ch as Control).get_global_rect()
				if cr.size.x > 4.0 and cr.size.y > 4.0:
					kids.append([ch, cr])
		for i in kids.size():
			for j in range(i + 1, kids.size()):
				var ra: Rect2 = kids[i][1]
				var rb: Rect2 = kids[j][1]
				if ra.grow(-1.5).intersects(rb.grow(-1.5)):
					check(false, "%s: sibling overlap in %s: %s (%s) vs %s (%s)" % [tag, box.name, kids[i][0].name, str(ra), kids[j][0].name, str(rb)])


func _setup_debrief_run(fac: String, admiral: String, victory := false) -> void:
	c.rng.rnd_seed(3005)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["opts"]["playtestAll"] = false
	c.META["renown"] = 58
	c.META["stats"]["losses"] = 1
	c.META["stats"]["wins"] = 2
	c.META["mastery"][admiral] = 140
	for id in c.benchAdmirals(fac, admiral):
		c.META["mastery"][id] = 18.5
	c.tel_log.clear()
	c.RUN = null
	c.SAVED_RUN = null
	c.META["admirals"][admiral] = true
	c.newRun(admiral, fac)
	var R: Dictionary = c.RUN
	R["sector"] = 3 if victory else 2
	R["stats"] = {"battles": 7, "elites": 2, "bosses": 1, "kills": 31, "lost": 2}
	R["t0"] = c.now_ms() - 52 * 60000
	var flag = c.flagshipOf()
	flag["name"] = "Sunward Martyr of the Ninth Pyre"
	for ship in R["fleet"]:
		ship["car"] = {"dealt": 845, "kills": 9, "battles": 7}
	if not victory:
		ui._end_live_run = R
		ui._end_last_flagship = flag.duplicate(true)
		R["fleet"] = []
	R["fallen"] = c._migrate_fallen([
		{"name": "Ilse Marrow-Vance", "ship": "Sunward Martyr of the Ninth Pyre", "fac": fac, "rank": 2, "sector": 2},
		{"name": "Kestrel Dorn", "ship": "Bastion Hammer", "fac": fac, "rank": 1, "sector": 2},
	], fac, "test")
	for i in 6:
		R["sector"] = 1 + i / 2
		c.tel("battle_end", {"kind": "boss" if i == 3 else "battle", "result": "win", "lost": 1 if i in [2, 4] else 0})
	R["sector"] = 3 if victory else 2
	var patrons: Array = c.PATRONS.keys()
	R["coreSync"] = {patrons[0]: 9.0}
	c.META["favour"][patrons[0]] = 13.0
	var active_hunter = c.hunterActive()
	if active_hunter is Dictionary and not active_hunter.is_empty():
		active_hunter["met"] = 2
		active_hunter["scars"] = 1
		active_hunter["loot"] = 45
		var weak_keys: Array = active_hunter.get("weak", [])
		if not weak_keys.is_empty():
			c.hunterLessonAdd(active_hunter, str(weak_keys[0]), true)
			if weak_keys.size() > 1:
				active_hunter["revealed"] = [str(weak_keys[1])]
		var adapt_keys: Array = c.HUNTER_ADAPT.keys()
		if not adapt_keys.is_empty():
			active_hunter["adapt"] = [str(adapt_keys[0])]
	c.endRun(victory, false)


func _audit_debrief() -> void:
	for res in RESOLUTIONS:
		var measured_headline_px := {}
		var measured_body_px := {}
		var measured_heading_px := {}
		var measured_caption_px := {}
		var measured_headline_lh := {}
		var measured_heading_lh := {}
		var measured_body_lh := {}
		var measured_caption_lh := {}
		for scale in SCALES:
			root.size = res
			UiScale.set_player(scale)
			ui._rescale()
			_setup_debrief_run("meridian", "kassar", false)
			ui.render()
			await settle()
			var L = ui.debrief
			var tag := "Debrief %dx%d @ %.2f" % [res.x, res.y, scale]
			check(L != null and not L._compact, tag + ": uses full debrief sheet, never compact list")
			check(is_equal_approx(L.k, ui.k), tag + ": debrief k follows ui.k without clamping (%.3f vs %.3f)" % [L.k, ui.k])
			if L.sheet_scroll != null:
				check(L.sheet_scroll.scroll_vertical == 0, tag + ": starts at top headline (scroll_v=%d)" % L.sheet_scroll.scroll_vertical)

			# Verify full sheet elements stay intact: portraits, meters, timeline, heir cards, ship portrait.
			var timeline_node: Control = L.find_child("RunTimeline", true, false) as Control
			check(timeline_node != null and timeline_node.is_visible_in_tree() and timeline_node.size.x > 100.0 and timeline_node.size.y >= 20.0,
				tag + ": battle timeline present with non-zero size")
			if timeline_node != null:
				check(timeline_node.has_meta("mark_span"), tag + ": timeline records its mark span")
				var span: Vector2 = timeline_node.get_meta("mark_span", Vector2(-1, INF))
				check(span.x >= 0.0 and span.y <= timeline_node.size.y + 1.0,
					tag + ": timeline rings and marks stay inside the chart, off the sector labels (%s vs h=%.1f)" % [str(span), timeline_node.size.y])
			var tex_rects: Array = L.find_children("*", "TextureRect", true, false).filter(func(t):
				var tr := t as TextureRect
				return tr.is_visible_in_tree() and tr.texture != null and tr.texture != GS.ledger_veil() and tr.size.x > 20.0 and tr.size.y > 20.0)
			# Admiral portrait + heir crests (at least 3)
			check(tex_rects.size() >= 3, tag + ": portraits and heir crests intact (%d found)" % tex_rects.size())
			var meters: Array = L.find_children("*", "Control", true, false).filter(func(n):
				return (n as Control).is_visible_in_tree() and n.has_meta("value") and (n as Control).size.x > 20.0)
			check(meters.size() >= 4, tag + ": renown, admiral, and heir XP meters intact (%d found)" % meters.size())
			check(L.ship_portrait != null and L.ship_portrait.is_visible_in_tree() and L.ship_portrait.size.x > 80.0 and L.ship_portrait.size.y > 40.0,
				tag + ": flagship portrait container present (%s)" % (str(L.ship_portrait.size) if L.ship_portrait != null else "null"))
			check(L.cards.size() >= 2, tag + ": heir cards present (%d)" % L.cards.size())
			check(L.primary != null and L.primary.is_visible_in_tree() and L.exits.size() == 2, tag + ": primary CTA and exits present")

			# Measure rendered font sizes and line heights for headline, heading, outcome body, and caption.
			var max_head := 0
			var body_fs := 0
			var section_fs := 0
			var cap_fs := 0
			var head_lh := 0.0
			var body_lh := 0.0
			var section_lh := 0.0
			var cap_lh := 0.0
			for item in L.ink:
				var n: Control = item["node"]
				if not (n is Label) or not n.is_visible_in_tree():
					continue
				var lbl_n := n as Label
				var fs := lbl_n.get_theme_font_size("font_size")
				var rects := _label_glyph_rects(lbl_n)
				var lh: float = rects[0].size.y if not rects.is_empty() else 0.0
				if str(item["text"]) == "THE FLEET IS LOST":
					max_head = fs; head_lh = lh
				if str(item["text"]).begins_with("Fleet lost in Sector"):
					body_fs = fs; body_lh = lh
				if str(item["text"]) == "WHAT IT BOUGHT":
					section_fs = fs; section_lh = lh
				if str(item["text"]) == "RUN TIMELINE":
					cap_fs = fs; cap_lh = lh
			measured_headline_px[scale] = max_head
			measured_body_px[scale] = body_fs
			measured_heading_px[scale] = section_fs
			measured_caption_px[scale] = cap_fs
			measured_headline_lh[scale] = snappedf(head_lh, 0.1)
			measured_body_lh[scale] = snappedf(body_lh, 0.1)
			measured_heading_lh[scale] = snappedf(section_lh, 0.1)
			measured_caption_lh[scale] = snappedf(cap_lh, 0.1)

			_audit_tree(L, tag, ui.k, true)

			# Verify detail overlays (including Hunter) fit viewport with zero text overlaps at Larger.
			if is_equal_approx(scale, 1.3):
				for detail_key in ["record", "renown", "lineage", "cores", "hunter", "fleet", "losses"]:
					L.open_detail(detail_key)
					await settle(3)
					var ov: Control = L.overlay
					check(is_instance_valid(ov), tag + " detail " + detail_key + ": opens")
					if is_instance_valid(ov):
						var panels: Array = ov.find_children("*", "PanelContainer", true, false)
						check(not panels.is_empty(), tag + " detail " + detail_key + ": panel present")
						if not panels.is_empty():
							var pr := (panels[0] as Control).get_global_rect()
							check(root.get_visible_rect().grow(2.0).encloses(pr),
								tag + " detail " + detail_key + ": panel fits viewport (%s vs %s)" % [str(pr), str(root.get_visible_rect())])
						_audit_tree(ov, tag + " detail " + detail_key, ui.k, true)
						if detail_key == "hunter":
							var hunter_text := ""
							for rt in ov.find_children("*", "RichTextLabel", true, false):
								hunter_text += (rt as RichTextLabel).get_parsed_text() + "\n"
							check(hunter_text.contains("Hunter lesson:"), tag + " detail hunter: renders live Hunter lesson records")
					L.close_detail()
					await settle(2)

		print("Debrief %dx%d font_size(px): headline=%s section=%s outcome=%s caption=%s" % [
			res.x, res.y, str(measured_headline_px), str(measured_heading_px), str(measured_body_px), str(measured_caption_px)])
		print("Debrief %dx%d line_height(px): headline=%s section=%s outcome=%s caption=%s" % [
			res.x, res.y, str(measured_headline_lh), str(measured_heading_lh), str(measured_body_lh), str(measured_caption_lh)])
		check(measured_headline_px[1.0] < measured_headline_px[1.15] and measured_headline_px[1.15] < measured_headline_px[1.3],
			"Debrief %dx%d: headline font size grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_headline_px)])
		check(measured_heading_px[1.0] < measured_heading_px[1.15] and measured_heading_px[1.15] < measured_heading_px[1.3],
			"Debrief %dx%d: section heading grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_heading_px)])
		check(measured_body_px[1.0] < measured_body_px[1.15] and measured_body_px[1.15] < measured_body_px[1.3],
			"Debrief %dx%d: body font size grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_body_px)])
		check(measured_caption_px[1.0] < measured_caption_px[1.15] and measured_caption_px[1.15] < measured_caption_px[1.3],
			"Debrief %dx%d: caption font size grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_caption_px)])
		check(measured_headline_lh[1.0] < measured_headline_lh[1.15] and measured_headline_lh[1.15] < measured_headline_lh[1.3],
			"Debrief %dx%d: headline line height grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_headline_lh)])
		check(measured_heading_lh[1.0] < measured_heading_lh[1.15] and measured_heading_lh[1.15] < measured_heading_lh[1.3],
			"Debrief %dx%d: section line height grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_heading_lh)])
		check(measured_body_lh[1.0] < measured_body_lh[1.15] and measured_body_lh[1.15] < measured_body_lh[1.3],
			"Debrief %dx%d: outcome line height grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_body_lh)])
		check(measured_caption_lh[1.0] < measured_caption_lh[1.15] and measured_caption_lh[1.15] < measured_caption_lh[1.3],
			"Debrief %dx%d: caption line height grows Normal < Large < Larger (%s)" % [res.x, res.y, str(measured_caption_lh)])


func _audit_progression_lineage_help() -> void:
	c.RUN = null
	c.SAVED_RUN = null
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["opts"]["playtestAll"] = false
	c.META["renown"] = 125000
	c.META["stats"]["runs"] = 1240
	c.META["stats"]["wins"] = 420
	c.META["stats"]["losses"] = 820
	c.META["stats"]["best"] = 3
	c.META["stats"]["wonFacs"] = ["sunward", "meridian", "hullbreakers"]
	c.META["heatBest"] = {"sunward": 6, "meridian": 4, "hullbreakers": 3}
	for id in c.ADMIRALS:
		c.META["mastery"][id] = 340
		c.META["admirals"][id] = true
	c.META["fallen"] = c._migrate_fallen([
		{"name": "Commander Alexandros Vance-Keller", "ship": "Sunward Martyr of the Ninth Pyre", "fac": "sunward", "rank": 3, "sector": 3,
			"loss": {"battle": 9, "round": 6, "killer_ship_name": "Meridian Directorate Dreadnought", "weapon_name": "Heavy sear flank battery"}},
		{"name": "Sub-Marshal Talia Orlova", "ship": "Ashfall Hullbreaker Claimship", "fac": "hullbreakers", "rank": 2, "sector": 2,
			"loss": {"battle": 4, "round": 3, "hazard_name": "Hollow Sun tidal flare"}},
	], "sunward", "test")

	for res in RESOLUTIONS:
		for scale in SCALES:
			root.size = res
			UiScale.set_player(scale)
			ui._rescale()
			var base_tag := "%dx%d @ %.2f" % [res.x, res.y, scale]

			# Progression: all 6 tabs
			for tab in ["variants", "legacy", "mastery", "favour", "heat", "fallen"]:
				c.act("progTab", tab)
				ui.render()
				await settle()
				if tab == "variants":
					_click_disclosure(ui.page_box, "How renown works")
					_click_all_disclosures(ui.page_box, "Full specs", 2)
					await settle(3)
				_audit_tree(ui.page_box, "Progression/%s %s" % [tab, base_tag], ui.k, true)

			# Blocker #1 stress test: simultaneous wide 7-digit Progression counters at narrow 1280x1024 @ 1.3
			# must keep every counter intact on one unwrapped line while staying inside viewport width.
			if res == Vector2i(1280, 1024) and is_equal_approx(scale, 1.3):
				var saved_renown = c.META["renown"]
				var saved_stats: Dictionary = c.META["stats"].duplicate(true)
				c.META["renown"] = 9876543
				c.META["stats"]["runs"] = 7654321
				c.META["stats"]["best"] = 1234567
				c.META["stats"]["wins"] = 6543210
				c.act("progTab", "variants")
				ui.render()
				await settle()
				var stress_tag := "Progression/wide-counters %s" % base_tag
				_audit_tree(ui.page_box, stress_tag, ui.k, true)
				var expected_vals := {"9876543": false, "7654321": false, "1234567": false, "6543210": false}
				var vp_w := root.get_visible_rect().end.x
				for n in ui.page_box.find_children("*", "Label", true, false):
					var l := n as Label
					if not l.is_visible_in_tree():
						continue
					if expected_vals.has(l.text):
						expected_vals[l.text] = true
						var gr := l.get_global_rect()
						check(l.autowrap_mode == TextServer.AUTOWRAP_OFF,
							"%s: wide counter '%s' stays unwrapped (no mid-number split)" % [stress_tag, l.text])
						check(_label_glyph_rects(l).size() == 1,
							"%s: wide counter '%s' renders on one single line" % [stress_tag, l.text])
						check(gr.position.x >= -1.0 and gr.end.x <= vp_w + 1.0,
							"%s: wide counter '%s' fits viewport width (%.1f..%.1f vs %.1f)" % [stress_tag, l.text, gr.position.x, gr.end.x, vp_w])
				for k_val in expected_vals:
					check(bool(expected_vals[k_val]), "%s: rendered wide counter %s" % [stress_tag, k_val])
				c.META["renown"] = saved_renown
				c.META["stats"] = saved_stats

			# Lineage: longest admirals + longest skill names ("The Flagship Takes the First Scar", Matriarch, Kassar)
			for adm_id in ["matriarch", "kassar", "grax"]:
				if not c.LINEAGE_TREES.has(adm_id):
					continue
				c.act("lineage", adm_id)
				ui.render()
				await settle()
				_click_disclosure(ui.page_box, "Lineage details")
				_click_disclosure(ui.page_box, "Trunk: levels 1 to 4")
				await settle(3)
				_audit_tree(ui.page_box, "Lineage/%s %s" % [adm_id, base_tag], ui.k, true)

			# Help: Field manual, longest topic heading, and Keys with disclosures open
			for topic in [HD.TOPIC, "The run", "Cores, protocols and your flagship", "Keys"]:
				ui._help_topic = topic
				c.act("help")
				ui.render()
				await settle()
				if topic == HD.TOPIC:
					var man: Control = ui.page_box.find_child("FieldManualUpper", true, false) as Control; var sc: ScrollContainer = ui._page_scroll as ScrollContainer
					var caps: Array = ui.page_box.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and l.has_meta("help_caption")).map(func(l: Node) -> String: return (l as Label).text)
					check(caps == [HD.CAPTION_A1, HD.CAPTION_A2, HD.CAPTION_B1, HD.CAPTION_B2] and man != null and not man.find_children("*", "Control", true, false).any(func(n: Node) -> bool: return (n as Control).focus_mode != Control.FOCUS_NONE or (n as Control).mouse_filter != Control.MOUSE_FILTER_IGNORE), "Help/%s %s: 4 exact captions and quiet art" % [topic, base_tag])
					if sc != null:
						sc.scroll_vertical = maxi(0, int(ceilf(sc.get_v_scroll_bar().max_value - sc.get_v_scroll_bar().page))); await settle(2)
						var b2: Array = ui.page_box.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and str(l.get_meta("help_caption", "")) == "B2")
						check(b2.size() == 1 and sc.get_global_rect().grow(2.0).encloses((b2[0] as Control).get_global_rect()), "Help/%s %s: last tile reachable in well" % [topic, base_tag])
						sc.scroll_vertical = 0; await settle(2)
				elif topic == "Keys":
					_click_disclosure(ui.page_box, "More battle controls")
					_click_disclosure(ui.page_box, "First-use tips")
					await settle(3)
				_audit_tree(ui.page_box, "Help/%s %s" % [topic, base_tag], ui.k, true)


func _audit_career() -> void:
	var p := Career.default_profile()
	p.totals = {"runs": 24, "wins": 9, "battles": 148, "kills": 1234567, "flag_kills": 32, "captures": 19, "lost": 14}
	for id in ["vex", "kassar", "grax", "matriarch"]:
		p.admirals[id] = {
			"runs": 6, "wins": 2, "best": 3, "battles": 38, "kills": 1234567, "lost": 4,
			"titles": {"marksman": 2, "gunline": 1}, "last_title": "marksman",
			"flagships": ["Sunward Martyr of the Ninth Pyre", "Meridian Sovereign Anchor", "Ashfall Breaker"],
		}
	p.history = [{
		"fac": "meridian", "admiral": "kassar", "admiral_name": "First Admiral Ilsa Kassar",
		"title_name": "The Unbroken Line", "victory": true, "sector": 3, "battles": 11,
		"kills": 64, "lost": 2, "captures": 3, "flagship": "Sunward Martyr of the Ninth Pyre", "mins": 68, "t": 1700000000,
	}]
	p.chronicle = [{
		"fac": "meridian", "won": true, "rival": "Warlord Dorrin", "rival_fac": "Ashfall Hullbreakers",
		"said": {"b1": "Held the line at Meridian Gate.", "b2": "Refused the salvage tribute."},
		"first_lost": "Daybreak-class dreadnought",
	}]
	p.arc_rewards = {"meridian": {"title": "Holder of the Meridian Anchorage", "admirals": ["kassar"], "unlock": "h_interdictor_e"}}
	story.career.P = p

	for res in RESOLUTIONS:
		for scale in SCALES:
			root.size = res
			UiScale.set_player(scale)
			var scr = story.open_career()
			await settle()
			var base_tag := "%dx%d @ %.2f" % [res.x, res.y, scale]
			for tab in ["records", "medals", "titles", "history", "chronicle"]:
				scr.set_tab(tab)
				await settle()
				if tab == "records":
					_click_all_disclosures(scr, "Full record", 2)
					await settle(3)
					var lifetime: Control = scr.find_child("Lifetime", true, false) as Control
					if lifetime != null:
						for l in lifetime.find_children("*", "Label", true, false):
							var lbl_t := l as Label
							if lbl_t.has_meta("text_role") and str(lbl_t.get_meta("text_role")) == "label":
								var issue := Kit.text_issue(lbl_t.text, "Career", "label", lbl_t.get_theme_font("font"), lbl_t.get_theme_font_size("font_size"), lbl_t.size.x)
								check(issue.is_empty(), "Career/%s %s: lifetime tile label fits single line (%s)" % [tab, base_tag, issue])
				elif tab == "titles":
					_click_all_disclosures(scr, "Faction titles", 2)
					await settle(3)
				_audit_tree(scr, "Career/%s %s" % [tab, base_tag], UiScale.k_for(Vector2(res)), true)
			scr._close()
			await settle(3)


func _audit_shipyard() -> void:
	for fac_cfg in [
		{"fac": "sunward", "adm": "malek", "hulls": ["ascendant", "cathedral", "vs_harrow_t"], "cap": ["c_hulk"], "mods": ["prow", "crystal", "damcon"]},
		{"fac": "meridian", "adm": "kassar", "hulls": ["h_dread", "h_battleship", "h_interdictor_e"], "cap": [], "mods": ["impact_bracing", "spill", "regen"]},
		{"fac": "hullbreakers", "adm": "grax", "hulls": ["c_hulk", "c_barge"], "cap": [], "mods": ["prow", "impact_bracing"]},
		{"fac": "chorus", "adm": "matriarch", "hulls": ["b_razor_e", "b_brood"], "cap": [], "mods": ["prow", "damcon"]},
		{"fac": "eclipse", "adm": "vessane", "hulls": ["d_dread", "d_jackal_h"], "cap": [], "mods": ["prow", "crystal"]},
	]:
		var fac: String = fac_cfg["fac"]
		var adm: String = fac_cfg["adm"]
		c.rng.rnd_seed(3005)
		c.META = c.migrateMeta(c.defaultMeta())
		c.META["admirals"][adm] = true
		c.newRun(adm, fac)
		c.RUN["credits"] = 450
		c.RUN["bio"] = 450
		c.RUN["cpCap"] = 36
		c.RUN["inventory"] = ["prow", "crystal", "damcon"]
		var flag: Dictionary = c.flagshipOf()
		flag["name"] = "Sunward Martyr of the Ninth Pyre"
		flag["hp"] = maxf(10.0, floorf(c.derive(flag)["maxHp"] * 0.65))
		flag["mods"] = ["prow", "crystal"]
		flag["cap"]["full_name"] = "Commander Alexandros Vance-Keller"
		flag["cap"]["callsign"] = "IRONCLAD SENTINEL"
		flag["cap"]["trait_line"] = "Veteran gunner who steadies flank batteries under heavy counterfire."
		flag["cap"]["perks"] = [c.PERKS.keys()[0]]
		var extra_tpls: Array = fac_cfg["hulls"].filter(func(h): return c.HULLS.has(h))
		for tpl in extra_tpls.slice(0, 2):
			var sh := c.newShip(tpl)
			sh["name"] = str(c.HULLS[tpl]["n"])
			c.RUN["fleet"].append(sh)
		var valid_hulls: Array = fac_cfg["hulls"].filter(func(h): return c.HULLS.has(h))
		var valid_cap: Array = fac_cfg["cap"].filter(func(h): return c.HULLS.has(h))
		var valid_mods: Array = fac_cfg["mods"].filter(func(m): return c.MODULES.has(m))
		var stop := {"id": "SY-3005", "type": "shipyard", "stock": {"hulls": valid_hulls, "cap": valid_cap, "mods": valid_mods, "sold": []}}
		if fac == "eclipse":
			c.RUN["cores"] = ["d_jackal_h"]
		c.shipyardScreen(stop)

		for res in RESOLUTIONS:
			for scale in SCALES:
				root.size = res
				UiScale.set_player(scale)
				ui._rescale()
				ui.render()
				await settle()
				var tag := "Shipyard/%s %dx%d @ %.2f" % [fac, res.x, res.y, scale]
				var yard: Yard = null
				for ch in ui.page_box.get_children():
					if ch is Yard and not ch.is_queued_for_deletion():
						yard = ch
						break
				check(yard != null, tag + ": yard mounted")
				if yard == null:
					continue

				# 1. Closed summary + list + roster row wrap/fit verification
				_audit_tree(ui.page_box, tag + " [closed]", ui.k, true)
				for row in yard._roster.get_children():
					var row_rect := (row as Control).get_global_rect()
					for l in row.find_children("*", "Label", true, false):
						var lbl_r := l as Label
						if lbl_r.text == "●":
							continue
						# A one-line label (the tags, a slot figure; issue 4299) is as wide as its words, so it is never cut either.
						var whole := lbl_r.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and lbl_r.get_theme_font("font").get_string_size(
							lbl_r.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_r.get_theme_font_size("font_size")).x <= lbl_r.size.x + 1.0
						check(lbl_r.autowrap_mode != TextServer.AUTOWRAP_OFF or whole,
							tag + ": shipyard roster label wraps instead of truncating: " + lbl_r.text)
						check(row_rect.grow(2.0).encloses(lbl_r.get_global_rect()),
							tag + ": shipyard roster label fits inside row button: " + lbl_r.text)

				# Verify Leave shipyard button does not overlap shipyard inspector controls.
				var leave_btn: Button = null
				for b in ui.page_box.find_children("*", "Button", true, false):
					if (b as Button).text == "Leave shipyard":
						leave_btn = b as Button
						break
				if leave_btn != null and yard._inspector != null:
					var apart: Control = yard._inspector.find_child("ApartRow", true, false) as Control
					if apart != null and apart.is_visible_in_tree():
						check(not leave_btn.get_global_rect().grow(-1.0).intersects(apart.get_global_rect().grow(-1.0)),
							tag + ": Leave shipyard overlaps Decommission row (%s vs %s)" % [str(leave_btn.get_global_rect()), str(apart.get_global_rect())])

				# 2. Open Shipyard details, Captain details, Offer details, and Full specs drawers
				_click_disclosure(yard, "Shipyard details")
				_click_disclosure(yard, "Captain details")
				_click_all_disclosures(yard, "Offer details", 2)
				await settle(3)
				_click_all_disclosures(yard, "Full specs", 3)
				await settle(4)
				_audit_tree(ui.page_box, tag + " [open drawers]", ui.k, true)

				# 3. Tooltips & hover preview check
				var tip_count := 0
				for b in yard.find_children("*", "Button", true, false):
					if (b as Button).is_visible_in_tree() and not (b as Button).tooltip_text.is_empty():
						tip_count += 1
				check(tip_count >= 3, tag + ": shipyard buttons carry tooltips (%d)" % tip_count)
				var repair_btn: Button = null
				for b in yard.find_children("*", "Button", true, false):
					if b.get_meta("press_act", "") == "repair":
						repair_btn = b as Button
						break
				if repair_btn != null:
					repair_btn.get_parent().mouse_entered.emit()
					await settle(3)
					_audit_tree(ui.page_box, tag + " [preview]", ui.k, true)
					repair_btn.get_parent().mouse_exited.emit()
					await settle(2)


func _run() -> void:
	var err := c.load_tables()
	if not err.is_empty():
		printerr("Table load error: " + err)
		quit(2)
		return
	Kit.T3.force_reduce_motion = true   # this check measures blocks at rest, and they glide open (issue 4721); clear_all() below resets it
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.arcs_on = false

	var host := Node.new()
	root.add_child(host)
	ui = UI.new()
	host.add_child(ui)
	story = Story.new()
	story.name = "Story"
	story.C = c
	story.career.persist = false
	host.add_child(story)
	ui.bind(c)
	ui.teaching.disabled = true
	ui.use_3d_map = false
	root.content_scale_size = Vector2i.ZERO
	await settle()

	await _audit_debrief()
	await _audit_progression_lineage_help()
	await _audit_career()
	await _audit_shipyard()

	UiScale.set_player(1.0)
	host.queue_free()
	await settle()
	preload("res://render/static_caches.gd").clear_all()
	print("UI overflow 3005 check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
