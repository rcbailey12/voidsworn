extends SceneTree
# Issue 3111 run 2: a 2D picture of the new pre-fire hit odds and the blocked-shot area, built from live rules on scenario
# s983_station_plain (the R314 station map, Hullbreakers). It uses the real ShipPlate marker and the ledger's odds text,
# but draws the board flat; it is NOT a capture of the battle scene. Run (cloud, compatibility renderer):
#   xvfb-run -a -s "-screen 0 1600x900x24" godot --rendering-driver opengl3 --path godot --script <abs path> -- <out.png>
const API := preload("res://rules/battle_api.gd")
const Plate := preload("res://ui/battle/ship_plate.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const GS := preload("res://ui/theme/glass_shell.gd")

var api
var lines: Array = []

class Board extends Control:
	var cells := {}       # "q,r" -> colour
	var rims := {}        # "q,r" -> [colour, width]
	var ships: Array = []  # [q, r, colour]
	var shot := []        # [from q,r, to q,r, colour]
	var S := 30.0
	var O := Vector2(60, 120)
	func px(q: float, r: float) -> Vector2:
		return O + Vector2(S * 1.5 * q, S * sqrt(3.0) * (r + q / 2.0))
	func hexpts(c: Vector2, s: float) -> PackedVector2Array:
		var p := PackedVector2Array()
		for i in 7: p.append(c + Vector2(cos(PI / 3.0 * i), sin(PI / 3.0 * i)) * s)
		return p
	func _draw() -> void:
		for k in cells:
			var qr = String(k).split(","); var c := px(float(qr[0]), float(qr[1]))
			draw_colored_polygon(hexpts(c, S * 0.97).slice(0, 6), cells[k])
			draw_polyline(hexpts(c, S * 0.97), Color(1, 1, 1, 0.08), 1.0)
		for k in rims:
			var qr = String(k).split(","); var c := px(float(qr[0]), float(qr[1]))
			draw_polyline(hexpts(c, S * 0.9), rims[k][0], rims[k][1])
		if not shot.is_empty():
			draw_dashed_line(px(shot[0], shot[1]), px(shot[2], shot[3]), shot[4], 2.5, 10.0)
		for s in ships:
			draw_circle(px(s[0], s[1]), S * 0.45, s[2])

func _init() -> void:
	_go.call_deferred()

func _go() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://odds.png"
	api = API.new(); api.load_rules()
	api.new_battle_scenario("s983_station_plain", 98322)
	var R = api.R
	var c: Dictionary = R.TERRAIN_META["station"]
	var me: Dictionary = R.alive("player").filter(func(x): return x["weapons"].any(func(w): return w["k"] == "torp"))[0]
	var foes: Array = R.alive("enemy").filter(func(x): return not R.jt(x.get("isSq")))
	# Ryan's shot 5/6: our ship on one side of the station, a raider tucked against its far edge
	var cq := int(c.q); var cr := int(c.r)
	me.merge({"q": cq - 4, "r": cr + 3, "facing": 0, "hexMoved": 0}, true)
	foes[0].merge({"q": cq + 2, "r": cr - 1, "facing": 3, "hexMoved": 0}, true)   # hides behind the station
	foes[1].merge({"q": cq - 1, "r": cr + 4, "facing": 3, "hexMoved": 0}, true)   # close, clear line
	foes[2].merge({"q": cq + 3, "r": cr + 2, "facing": 3, "hexMoved": 0}, true)   # far, clear line
	# turn our ship to the facing where the most guns bear on the two clear targets, as a player would
	var best_f := 0; var best_n := -1
	for fc in 6:
		me["facing"] = fc
		var n := 0
		for w in api.ui_info(str(me["id"]))["weapons"]:
			for t in w["targets"]:
				if t["can"]: n += 1
		if n > best_n: best_n = n; best_f = fc
	me["facing"] = best_f
	var bd := Board.new(); bd.size = Vector2(900, 780)
	var qmin := cq - 7; var qmax := cq + 6
	for q in range(qmin, qmax + 1):
		for r in range(cr - 6 - (q - cq) / 2, cr + 7 - (q - cq) / 2):
			var t = R.terr(q, r)
			var k := "%d,%d" % [q - qmin, r - cr + 4]
			bd.cells[k] = Color("#3a3833") if str(t) == "station" else (Color("#2a2420") if R.blocks(t) else Color("#14161b"))
	var shift := func(q, r): return Vector2(float(q) - qmin, float(r) - cr + 4)
	var blocked: Dictionary = foes[0]
	var lb: Array = api.line_blockers(me, blocked)
	for h in api.blocker_area(lb):
		var v: Vector2 = shift.call(h["q"], h["r"]); bd.rims["%d,%d" % [v.x, v.y]] = [Color(GS.MAP_EMBER, 0.45), 1.5]
	for h in lb:
		var v: Vector2 = shift.call(h["q"], h["r"]); bd.rims["%d,%d" % [v.x, v.y]] = [GS.MAP_EMBER, 4.0]
	var a: Vector2 = shift.call(me.q, me.r); var b: Vector2 = shift.call(blocked.q, blocked.r)
	bd.shot = [a.x, a.y, b.x, b.y, Color(1, 0.6, 0.3, 0.8)]
	bd.ships.append([a.x, a.y, GS.FRIEND])
	var root_c := Control.new(); root_c.size = Vector2(1600, 900)
	var bg := ColorRect.new(); bg.color = Color("#0b0d12"); bg.size = root_c.size; root_c.add_child(bg)
	root_c.add_child(bd); bd.position = Vector2(0, 60)
	var info: Dictionary = api.ui_info(str(me["id"]))
	var side := "[b][color=#f0eade]%s[/color][/b] [color=#c4beb0](%s) planning its shots[/color]\n\n" % [me["name"], me["cls"]]
	for f in foes:
		var v: Vector2 = shift.call(f.q, f.r)
		bd.ships.append([v.x, v.y, GS.FOE])
		var per_gun: Array = []; var hi := -1; var lo := 999; var bearing := 0
		for w in info["weapons"]:
			var wd: Dictionary = me["weapons"][int(w["i"])]
			if wd["k"] == "flak": continue
			for t in w["targets"]:
				if str(t["id"]) != str(f["id"]) or not t["can"]: continue
				bearing += 1; hi = maxi(hi, int(t["hit"])); lo = mini(lo, int(t["hit"]))
				per_gun.append([str(wd.get("n", wd["id"])), int(t["hit"])])
		var plate = Plate.new()
		var hullf: float = float(f["hp"]) / float(f["maxHp"]) if f.has("maxHp") else 1.0
		plate.present({"friend": false, "disabled": false, "crippled": false, "spent": false, "hull_fraction": hullf, "shield": 1.0, "shield_max": 1.0, "odds": hi}, false, 60.0, 1.6)
		plate.visible = true
		plate.position = bd.position + bd.px(v.x, v.y) + Vector2(-30, -62)
		root_c.add_child(plate)
		var tgt := {"hit": hi, "hit_lo": lo, "bearing": bearing, "per_gun": per_gun, "gun": per_gun[0][0] if per_gun.size() > 0 else ""}
		side += "[b][color=#f0eade]%s[/color][/b] [color=#c4beb0]%s, evasion %d, %d hexes[/color]\n" % [f["name"], f["cls"], int(f["ev"]), int(R.hdist(me, f))]
		if bearing == 0:
			var why := "out of range or arc"
			var kinds := {}
			for h in api.line_blockers(me, f): kinds[str(h.kind)] = true
			if kinds.has("station"): why = "Blocked by the marked station. Its whole outlined area blocks shots, not only the part you can see."
			elif not kinds.is_empty(): why = "Blocked by %s (not outlined in this drawing)." % ", ".join(kinds.keys())
			side += "[color=#ff8a3a]No gun can fire.[/color] [color=#c4beb0]%s[/color]\n\n" % why
		else:
			side += "Firing summary: [b][color=#ff8a3a]%s[/color][/b]\n[color=#9aa393]%s[/color]\n\n" % [Ledger.odds_text(tgt), Ledger.odds_tip(tgt)]
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new(); sb.bg_color = Color(0.05, 0.05, 0.06, 0.96); sb.border_color = Color(1, 1, 1, 0.12); sb.set_border_width_all(1)
	sb.content_margin_left = 14; sb.content_margin_right = 14; sb.content_margin_top = 10; sb.content_margin_bottom = 10
	pc.add_theme_stylebox_override("panel", sb)
	var rt := RichTextLabel.new(); rt.bbcode_enabled = true; rt.fit_content = true; rt.scroll_active = false
	rt.custom_minimum_size = Vector2(640, 0)
	rt.add_theme_font_size_override("normal_font_size", 18); rt.add_theme_font_size_override("bold_font_size", 18)
	rt.text = side
	pc.add_child(rt); pc.position = Vector2(930, 80); root_c.add_child(pc)
	var head := Label.new(); head.text = "Issue 3111 r2: hit % on enemy markers, firing summary, blocked area. Flat drawing from live rules (station map), not an in-game capture."
	head.position = Vector2(30, 18); head.add_theme_font_size_override("font_size", 20); head.add_theme_color_override("font_color", Color("#c4beb0"))
	root_c.add_child(head)
	root.add_child(root_c)
	for i in 8: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out)
	quit()
