extends SceneTree
# Issue 3111: a text picture of the target hover's new hit breakdown, built from live rules on scenario s29 (the Cinder
# torpedo fleet). It copies the hover's row format and colours (battle.gd _attack_tip, hud.gd BB_MAP); it is NOT a
# capture of the battle scene. Run (cloud, compatibility renderer):
#   xvfb-run -a -s "-screen 0 1600x900x24" godot --rendering-driver opengl3 --path godot --script <abs path> -- <out.png>
const API := preload("res://rules/battle_api.gd")
const Brand := preload("res://ui/battle/brand.gd")

func _init() -> void:
	_go.call_deferred()

func _go() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/tip.png"
	var api := API.new(); api.load_rules()
	api.new_battle_scenario("s29", 3111)
	var R = api.R
	R.B["terrain"].clear()
	var me: Dictionary = R.alive("player").filter(func(x): return x["weapons"].any(func(w): return w["k"] == "torp"))[0]
	var foes: Array = R.alive("enemy").filter(func(x): return not R.jt(x.get("isSq")))
	foes.sort_custom(func(a, b): return float(a["ev"]) > float(b["ev"]))
	var small: Dictionary = foes[0]; var big: Dictionary = foes[foes.size() - 1]
	me.merge({"q": 3, "r": 6, "facing": 0, "hexMoved": 0}, true)
	small.merge({"q": 5, "r": 6, "facing": 3, "hexMoved": 0}, true)
	big.merge({"q": 8, "r": 5, "facing": 3, "hexMoved": 0}, true)
	R.B["terrain"][R.hkey(5, 6)] = "neb"
	var panels := []
	for t in [small, big]:
		var rows := "[b][color=#f0eade]%s[/color][/b]\n[color=#c4beb0]%s, evasion %d, %d hexes away%s[/color]\n" % [t["name"], str(t["cls"]), int(t["ev"]), int(R.hdist(me, t)), ", in a nebula" if R.terr(int(t["q"]), int(t["r"])) == "neb" else ""]
		for w in me["weapons"]:
			if w["k"] == "flak": continue
			var hc: float = R.hitChance(me, w, t)
			rows += "%s  [b][color=#ff8a3a]%d%%[/color][/b]\n" % [str(w.get("n", w["id"])), int(hc)]
			rows += "[color=#9aa393][font_size=15]%s[/font_size][/color]\n" % R.hitWhyText(me, w, t, hc)
		panels.append(rows)
	var root_c := Control.new(); root_c.size = Vector2(1600, 900)
	var bg := ColorRect.new(); bg.color = Color("#0b0d12"); bg.size = root_c.size; root_c.add_child(bg)
	var head := Label.new(); head.text = "Issue 3111 r1, hover hit breakdown: text check from live rules, not an in-game capture. " + str(me["name"]) + " firing."
	head.position = Vector2(30, 20); head.add_theme_font_size_override("font_size", 20); head.add_theme_color_override("font_color", Color("#c4beb0"))
	root_c.add_child(head)
	var x := 30.0
	for p in panels:
		var pc := PanelContainer.new()
		var sb := StyleBoxFlat.new(); sb.bg_color = Color(0.05, 0.05, 0.06, 0.96); sb.border_color = Color(1, 1, 1, 0.12); sb.set_border_width_all(1)
		sb.content_margin_left = 14; sb.content_margin_right = 14; sb.content_margin_top = 10; sb.content_margin_bottom = 10
		pc.add_theme_stylebox_override("panel", sb)
		var rt := RichTextLabel.new(); rt.bbcode_enabled = true; rt.fit_content = true; rt.scroll_active = false
		rt.custom_minimum_size = Vector2(740, 0)
		var f = Brand.load_font("res://ui/theme/fonts/Barlow-Regular.ttf")
		if f != null: rt.add_theme_font_override("normal_font", f)
		var fb = Brand.load_font("res://ui/theme/fonts/Barlow-Medium.ttf")
		if fb != null: rt.add_theme_font_override("bold_font", fb)
		rt.add_theme_font_size_override("normal_font_size", 18); rt.add_theme_font_size_override("bold_font_size", 18)
		rt.text = p
		pc.add_child(rt); pc.position = Vector2(x, 70); root_c.add_child(pc)
		x += 780
	root.add_child(root_c)
	for i in 8: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("saved ", out, " ", img.get_size())
	quit()
