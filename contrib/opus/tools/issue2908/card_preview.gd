extends SceneTree
# Issue 2908 run 7: a CPU preview of ONE Sunward split fire card (centre lobe), run 6 (c7b29080) vs run 7 maths, at
# +0.1, +0.3, +0.45 and +0.6 s, over a dark sky. Not an in-game frame: no billboard motion, flow warp, bloom or AgX,
# only a hue-keeping tonemap. It shows colour and where the soot sits on the card. The PC look (LOOK2908R7) is the proof.
#   godot --headless --path godot --script <abs path>/card_preview.gd -- out.png

const PILOT := preload("res://fx/layers/pilot.gd")
const CORE := preload("res://fx/layers/core.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RL := preload("res://render/look.gd")
const AGES := [0.10, 0.30, 0.45, 0.60]
const SCALE := 3
const BG := Color(0.07, 0.09, 0.15)  # a lit nebula, so the soot shows as cover


func _init() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/card_preview.png"
	var mid := LOOK.core("voidsworn")
	var rim := PILOT._fire_color(LOOK.of("voidsworn")["death"], "rim", mid)
	var ramp := PILOT.fire_ramp(mid.lerp(Color.WHITE, 0.58), mid, rim)
	var dir := PILOT.DIR + "lw_core_sunward_heavy_hit/lw_core_sunward_heavy_hit_"
	var col := Image.new()
	col.load_png_from_buffer(FileAccess.get_file_as_bytes(dir + "color.png"))
	var thk := Image.new()
	thk.load_png_from_buffer(FileAccess.get_file_as_bytes(dir + "thickness.png"))
	var cell := col.get_width() >> 2
	var w := int(PILOT.IMPACT_CROP * cell)
	var uv: Array = PILOT.event(PILOT.HIT)["origin_uv"]
	var lo := Vector2i(Vector2(uv[0], uv[1]) * cell) - Vector2i(w / 2, w / 2)
	var clock: float = CORE.sunward_scale("cruiser", false, 1.0).y
	var life := PILOT.SPLIT_FIRE_END
	var hold := PILOT.SPLIT_FIRE_HOLD
	var peak := clock * 0.28
	var roll := PILOT.FIRE_ROLL_END
	var gain: float = RL.FX_GAIN[RL.TONEMAP]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_VALUE_CUBIC
	noise.fractal_octaves = 4
	noise.frequency = 1.0
	var sheet := Image.create(w * SCALE * AGES.size(), w * SCALE * 2, false, Image.FORMAT_RGB8)
	for run in 2:
		for ai in AGES.size():
			var age_s: float = AGES[ai]
			var old_age := clampf(age_s / clock, 0.0, 1.0)
			var held_age := lerpf(0.15 / clock, roll * 0.86, clampf((age_s - 0.15) / (life - 0.15), 0.0, 1.0))
			var age := lerpf(old_age, held_age, smoothstep(0.15, 0.24, age_s))
			var frame := lerpf(1.0, 3.0, smoothstep(0.0, roll, age)) + 3.0 * smoothstep(roll, 1.0, age)
			var a := floori(frame)
			var blend := frame - a
			var ca := Vector2i(a % 4, a >> 2) * cell + lo
			var cb := Vector2i((a + 1) % 4, (a + 1) >> 2) * cell + lo
			var fade := 1.0 - smoothstep(0.70, 1.0, age)
			var swell := lerpf(0.54, 1.0, smoothstep(0.0, peak, age_s)) * (1.0 - smoothstep(hold, life, age_s))
			for y in w:
				for x in w:
					var p := Vector2i(x, y)
					var d := lerpf(col.get_pixelv(ca + p).a, col.get_pixelv(cb + p).a, blend)
					var keep := lerpf(thk.get_pixelv(ca + p).b, thk.get_pixelv(cb + p).b, blend)
					var px := Vector2i(clampi(x + 1, 0, w - 1), y)
					var mx := Vector2i(clampi(x - 1, 0, w - 1), y)
					var py := Vector2i(x, clampi(y + 1, 0, w - 1))
					var my := Vector2i(x, clampi(y - 1, 0, w - 1))
					var n := Vector3(-(thk.get_pixelv(ca + px).r - thk.get_pixelv(ca + mx).r) * 26.0,
						(thk.get_pixelv(ca + py).r - thk.get_pixelv(ca + my).r) * 26.0, 0.5).normalized()
					var lit := 0.25 + 0.55 * maxf(n.dot(Vector3(0.45, 0.70, 0.55).normalized()), 0.0) + thk.get_pixelv(ca + p).g * 0.2
					var rgb_a := _shade(run == 1, ramp, gain, d, keep, lit, (Vector2(p) / float(w) - Vector2(0.5, 0.5)).length(),
						age_s, life, hold, 0.5 + 0.5 * noise.get_noise_2d(float(x) / w * 6.0 + age_s * 0.6, float(y) / w * 6.0 - age_s * 0.9))
					var alpha: float = rgb_a.a * fade * swell
					var c := Color(rgb_a.r, rgb_a.g, rgb_a.b) * alpha + BG * (1.0 - alpha)
					var l := maxf(c.r, maxf(c.g, c.b))
					c = (c / (1.0 + l)).linear_to_srgb() if l > 0.0 else c
					sheet.fill_rect(Rect2i(Vector2i((ai * w + x) * SCALE, (run * w + y) * SCALE), Vector2i(SCALE, SCALE)), c)
	sheet.save_png(out)
	print("CARD_PREVIEW ", out, " ", sheet.get_size())
	quit()


static func _vivid(ramp: GradientTexture1D, heat: float) -> Color:
	var c := ramp.gradient.sample(clampf(heat, 0.0, 1.0))
	var m := maxf(c.r, 0.0001)
	return Color(m, m * pow(clampf(c.g / m, 0.0, 1.0), PILOT.SPLIT_VIVID), m * pow(clampf(c.b / m, 0.0, 1.0), PILOT.SPLIT_VIVID))


static func _shade(r7: bool, ramp: GradientTexture1D, gain: float, d: float, keep: float, lit: float, r: float,
		t: float, life: float, hold: float, billow: float) -> Color:
	var ridge := smoothstep(0.11, 0.43, keep)
	var cool := smoothstep(0.13, 0.25, minf(t, 0.15))
	var hot_open := smoothstep(0.26, 0.52, keep) * (1.0 - smoothstep(0.04, 0.13, r)) * (1.0 - smoothstep(0.09, 0.15, t)) if r7 \
		else smoothstep(0.22, 0.50, keep) * (1.0 - smoothstep(0.055, 0.19, r)) * (1.0 - smoothstep(0.095, 0.16, t))
	var heart_r := lerpf(0.10, 0.05, smoothstep(0.15, 0.40, t))
	var hot_late := smoothstep(0.40, 0.52, keep) * (1.0 - smoothstep(heart_r * 0.40, heart_r, r)) \
		* smoothstep(0.11, 0.17, t) * (1.0 - smoothstep(0.30, 0.42, t))
	var burn := 1.0 - smoothstep(0.38, hold, t)
	var flame: Color
	var embers: Color
	var tongue: Color
	if r7:
		flame = _vivid(ramp, lerpf(0.30, 0.60, ridge)) * lerpf(0.60, 1.30, ridge)
		embers = _vivid(ramp, 0.28) * (0.36 * ridge)
		tongue = _vivid(ramp, lerpf(0.38, 0.62, ridge) * lerpf(0.82, 1.0, burn)) * (lerpf(0.70, 1.20, ridge) * lerpf(0.65, 1.0, burn))
	else:
		flame = ramp.gradient.sample(lerpf(0.33, 0.62, ridge)) * lerpf(0.55, 1.60, ridge)
		embers = ramp.gradient.sample(0.28) * (0.36 * ridge)
		tongue = ramp.gradient.sample(lerpf(0.36, 0.58, ridge) * lerpf(0.82, 1.0, burn)) * (lerpf(0.55, 1.20, ridge) * lerpf(0.60, 1.0, burn))
	var cf := flame.lerp(embers, cool).lerp(tongue, smoothstep(0.15, 0.22, t))
	cf = cf.lerp(ramp.gradient.sample(1.0) * 1.6, hot_late)
	var fire := cf.lerp(ramp.gradient.sample(1.0) * (2.4 if r7 else 3.0), hot_open) * gain
	var tongues := (smoothstep(0.10, 0.34, d) if r7 else smoothstep(0.075, 0.39, d)) * lerpf(0.34, 1.0, ridge)
	var held := smoothstep(0.20, 0.34, d) * smoothstep(0.26, 0.38, keep) if r7 \
		else smoothstep(0.14, 0.42, d) * smoothstep(0.26, 0.40, keep)
	var fire_a := maxf(maxf(lerpf(tongues, held, smoothstep(0.15, 0.24, t)), hot_open * 0.9), hot_late * 0.9)
	var soot_a: float
	var soot: Color
	var timing := smoothstep(0.10, 0.18, t) * (1.0 - smoothstep(0.45, life, t))
	if r7:
		soot_a = smoothstep(PILOT.SPLIT_SOOT_FROM, PILOT.SPLIT_SOOT_FULL, d + (billow - 0.5) * 0.22) \
			* (1.0 - smoothstep(PILOT.SPLIT_SOOT_REACH - 0.12, PILOT.SPLIT_SOOT_REACH, r)) * timing * PILOT.SPLIT_SOOT_ALPHA
		var relief := clampf(lit * lerpf(0.70, 1.20, billow), 0.0, 1.0)
		soot = Color(PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK).lerp(
			Color(PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT), relief * relief) * Color(1.0, 0.92, 0.86) \
			* gain * lerpf(1.0, 0.65, smoothstep(0.45, 0.85, d)) + _vivid(ramp, 0.30) * (0.14 * gain * smoothstep(0.20, 0.30, keep) * burn)
	else:
		soot_a = smoothstep(0.03, 0.16, d) * timing * 0.92
		soot = Color(0.012, 0.012, 0.012).lerp(Color(0.035, 0.035, 0.035), clampf(lit, 0.0, 1.0)) * Color(1.0, 0.92, 0.86) * gain
	var cover := fire_a + soot_a * (1.0 - fire_a)
	var rgb := (fire * fire_a + soot * (soot_a * (1.0 - fire_a))) / maxf(cover, 0.0001)
	return Color(rgb.r, rgb.g, rgb.b, cover)
