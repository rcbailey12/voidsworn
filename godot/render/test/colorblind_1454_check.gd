# Issue 1454 CB-1: Colorblind mode. Headless:
#   godot --headless --path godot --script res://render/test/colorblind_1454_check.gd
# 1. The board ring roles that told apart only by red against orange (target, in reach from the plan, the hovered hex,
#    danger) each get their own line shape in colorblind mode, and no shape when it is off (the board as before).
# 2. Colour distance, the same measure as glass_shell's FRIEND note (CIE76 in Lab), on normal vision and on simulated
#    protanopia, deuteranopia and tritanopia (Machado, Oliveira and Fernandes 2009, severity 1, in linear light): every pair
#    of the colorblind ring colours that can share a board (and each against the blue move rim) stays at least MIN_DE apart,
#    and the colorblind set's worst pair beats today's worst pair on every vision type.
# 3. The setting: a Settings switch (end of the Battle column: the Comfort column is full at Larger), a known saved key,
#    off by default.
extends SceneTree

const Board := preload("res://render/board.gd")
const LS := preload("res://render/line_style.gd")
const Title := preload("res://main/title.gd")
const PlayerSettings := preload("res://main/player_settings.gd")

const MIN_DE := 40.0
# rows of the linear-RGB simulation matrices, severity 1.0
const CVD := {
	"normal": [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)],
	"protanopia": [Vector3(0.152286, 1.052583, -0.204868), Vector3(0.114503, 0.786281, 0.099216), Vector3(-0.003882, -0.048116, 1.051998)],
	"deuteranopia": [Vector3(0.367322, 0.860646, -0.227968), Vector3(0.280085, 0.672501, 0.047413), Vector3(-0.011820, 0.042940, 0.968881)],
	"tritanopia": [Vector3(1.255528, -0.076749, -0.178779), Vector3(-0.078411, 0.930809, 0.147602), Vector3(0.004733, 0.691367, 0.303900)],
}
# role pairs that can show on the board at once (target and danger share a colour on purpose: never in the same mode, and
# their shapes differ)
const PAIRS := [["target", "hover"], ["target", "target_plan"], ["hover", "target_plan"], ["danger", "hover"],
	["target", "move_rim"], ["hover", "move_rim"], ["target_plan", "move_rim"], ["danger", "move_rim"]]

var fails := 0


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		fails += 1


static func _lin(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)


static func _lab(c: Color, kind: String) -> Vector3:
	var l := Vector3(_lin(c.r), _lin(c.g), _lin(c.b))
	var m: Array = CVD[kind]
	l = Vector3(clampf((m[0] as Vector3).dot(l), 0, 1), clampf((m[1] as Vector3).dot(l), 0, 1), clampf((m[2] as Vector3).dot(l), 0, 1))
	var x := (0.4124 * l.x + 0.3576 * l.y + 0.1805 * l.z) / 0.95047
	var y := 0.2126 * l.x + 0.7152 * l.y + 0.0722 * l.z
	var z := (0.0193 * l.x + 0.1192 * l.y + 0.9505 * l.z) / 1.08883
	var f := func(t: float) -> float: return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0
	var fx: float = f.call(x)
	var fy: float = f.call(y)
	var fz: float = f.call(z)
	return Vector3(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))


static func delta_e(a: Color, b: Color, kind: String) -> float:
	return _lab(a, kind).distance_to(_lab(b, kind))


static func _palette(cb: bool) -> Dictionary:
	var p := {"move_rim": LS.ROLE["move_rim"]}
	for role in Board.CB_SHAPE:
		p[role] = Board.CB_COLOR[role] if cb else LS.ROLE[role]
	return p


func _init() -> void:
	# 1. shapes
	var shapes := {}
	for role in Board.CB_SHAPE:
		shapes[int(Board.CB_SHAPE[role])] = role
		_check(Board.cb_shape(LS.ROLE[role]) == int(Board.CB_SHAPE[role]) and Board.cb_color(LS.ROLE[role]) == Board.CB_COLOR[role],
			"%s maps to shape %d and its colorblind colour" % [role, int(Board.CB_SHAPE[role])])
	_check(shapes.size() == Board.CB_SHAPE.size() and not shapes.has(0), "each red or orange ring role has its own non-plain shape")
	_check(Board.cb_shape(LS.ROLE["move"]) == 0 and Board.cb_shape(LS.ROLE["ability"]) == 0, "other roles keep the plain line")
	var board = Board.new()
	board.ring_over = {"1,1": LS.ROLE["target"], "2,2": LS.ROLE["target_plan"], "3,3": LS.ROLE["danger"]}
	board.hover_key = "4,4"
	Board.colorblind = false
	var off := [board.ring_state("1,1"), board.ring_state("2,2"), board.ring_state("3,3"), board.ring_state("4,4")]
	_check(off.all(func(s): return int(s["shape"]) == 0) and (off[0]["color"] as Color) == LS.ROLE["target"]
		and (off[3]["color"] as Color) == LS.ROLE["hover"], "off: every ring is the plain line in today's colour")
	Board.colorblind = true
	var on := [board.ring_state("1,1"), board.ring_state("2,2"), board.ring_state("3,3"), board.ring_state("4,4"), board.ring_state("9,9")]
	_check(int(on[0]["shape"]) == 1 and int(on[1]["shape"]) == 2 and int(on[2]["shape"]) == 4 and int(on[3]["shape"]) == 3
		and int(on[4]["shape"]) == 0, "on: target brackets, plan dashes, danger dots, hover double line, plain grid untouched")
	Board.colorblind = false
	board.free()
	_check(Board.RING_SHADER.contains("shape = INSTANCE_CUSTOM.g"), "the ring shader reads the shape from the instance data")
	# 2. colour distance
	for kind in CVD:
		var worst := {}
		for cb in [false, true]:
			var p := _palette(cb)
			var low := INF
			var low_pair := ""
			for pr in PAIRS:
				var d := delta_e(p[pr[0]], p[pr[1]], kind)
				if d < low:
					low = d
					low_pair = "%s/%s" % pr
			worst[cb] = [low, low_pair]
		print("      %s: today worst %.1f (%s), colorblind worst %.1f (%s)" % [kind, worst[false][0], worst[false][1], worst[true][0], worst[true][1]])
		_check(float(worst[true][0]) >= MIN_DE, "%s: every colorblind ring pair at least %.0f apart (worst %.1f, %s)" % [kind, MIN_DE, worst[true][0], worst[true][1]])
		_check(float(worst[true][0]) > float(worst[false][0]), "%s: the colorblind set beats today's worst pair" % kind)
	# 3. the setting
	var in_settings := false
	for sec in Title.SETTINGS_LAYOUT:
		for item in sec[2]:
			if str(item[0]) == "toggle" and str(item[2]) == "colorblind": in_settings = true
	_check(in_settings, "Settings has the Colorblind mode switch")
	_check("colorblind" in PlayerSettings.SWITCHES, "the saved settings keep the colorblind switch")
	_check(FileAccess.get_file_as_string("res://main/main.gd").contains("\"colorblind\": false"), "it starts off")
	print("colorblind_1454: %d failed" % fails)
	quit(1 if fails > 0 else 0)
