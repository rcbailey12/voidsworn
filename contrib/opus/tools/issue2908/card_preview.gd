extends SceneTree
# Run 9: superseded by fire_render.gd (the real renderer with AgX). This preview still names run 8 constants
# (SPLIT_VIVID_LIFT, the old SPLIT_TONGUE_GAIN) that run 9 removed or changed, so it no longer runs as is.
# Issue 2908 run 8: a CPU preview of the Sunward split fire, run 7 (d2127330) vs run 8 maths, at +0.1, +0.3, +0.45 and
# +0.6 s, over a lit nebula colour. Each panel is the centre lobe plus the two side lobes (delayed 0.06 and 0.12 s,
# offset along the cut by the shader's lobe spacing), composited back to front, so soot stacking in the overlap shows.
# Not an in-game frame: no billboard motion, flow warp, bloom or AgX, only a hue-keeping tonemap. The PC look is the proof.
#   godot --headless --path godot --script <abs path>/card_preview.gd -- out.png

const PILOT := preload("res://fx/layers/pilot.gd")
const CORE := preload("res://fx/layers/core.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RL := preload("res://render/look.gd")
const AGES := [0.10, 0.30, 0.45, 0.60]
const SCALE := 3
const BG := Color(0.07, 0.09, 0.15)  # a lit nebula, so the soot shows as cover

var col := Image.new()
var thk := Image.new()
var cell := 0
var w := 0
var lo := Vector2i.ZERO
var ramp: GradientTexture1D
var gain := 1.0
var noise := FastNoiseLite.new()
var edge := FastNoiseLite.new()


func _init() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/card_preview.png"
	var mid := LOOK.core("voidsworn")
	var rim := PILOT._fire_color(LOOK.of("voidsworn")["death"], "rim", mid)
	ramp = PILOT.fire_ramp(mid.lerp(Color.WHITE, 0.58), mid, rim)
	var dir := PILOT.DIR + "lw_core_sunward_heavy_hit/lw_core_sunward_heavy_hit_"
	col.load_png_from_buffer(FileAccess.get_file_as_bytes(dir + "color.png"))
	thk.load_png_from_buffer(FileAccess.get_file_as_bytes(dir + "thickness.png"))
	cell = col.get_width() >> 2
	w = int(PILOT.IMPACT_CROP * cell)
	var uv: Array = PILOT.event(PILOT.HIT)["origin_uv"]
	lo = Vector2i(Vector2(uv[0], uv[1]) * cell) - Vector2i(w / 2, w / 2)
	gain = RL.FX_GAIN[RL.TONEMAP]
	for nz in [noise, edge]:
		nz.noise_type = FastNoiseLite.TYPE_VALUE_CUBIC
		nz.fractal_octaves = 4
		nz.frequency = 1.0
	var pad := w / 3
	var pw := w + pad * 2
	var sheet := Image.create(pw * SCALE * AGES.size(), pw * SCALE * 2, false, Image.FORMAT_RGB8)
	var shift := int(0.33 * PILOT.SPLIT_FLAME_RADIUS * w * 1.6)
	for run in 2:
		for ai in AGES.size():
			var age_s: float = AGES[ai]
			for y in pw:
				for x in pw:
					var c := BG
					# Side lobes first (behind), then the centre lobe.
					for lobe in [[shift, -int(shift * 0.3), 0.06, 1.0], [-shift, int(shift * 0.25), 0.12, 1.0], [0, 0, 0.0, 0.0]]:
						var t: float = age_s - float(lobe[2])
						if t <= 0.0: continue
						var p := Vector2i(x - pad - int(lobe[0]), y - pad - int(lobe[1]))
						if p.x < 1 or p.y < 1 or p.x >= w - 1 or p.y >= w - 1: continue
						var rgba := _lobe(run == 1, p, t, float(lobe[3]), PILOT.SPLIT_FIRE_HOLD - float(lobe[2]),
							PILOT.SPLIT_FIRE_END - float(lobe[2]))
						c = Color(rgba.r, rgba.g, rgba.b) * rgba.a + c * (1.0 - rgba.a)
					var l := maxf(c.r, maxf(c.g, c.b))
					c = (c / (1.0 + l)).linear_to_srgb() if l > 0.0 else c
					sheet.fill_rect(Rect2i(Vector2i((ai * pw + x) * SCALE, (run * pw + y) * SCALE), Vector2i(SCALE, SCALE)), c)
	sheet.save_png(out)
	print("CARD_PREVIEW ", out, " ", sheet.get_size())
	quit()


func _lobe(r8: bool, p: Vector2i, age_s: float, side: float, hold: float, life: float) -> Color:
	var clock: float = CORE.sunward_scale("cruiser", false, 1.0).y
	var peak := clock * 0.28
	var roll := PILOT.FIRE_ROLL_END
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
	var d := lerpf(col.get_pixelv(ca + p).a, col.get_pixelv(cb + p).a, blend)
	var keep := lerpf(thk.get_pixelv(ca + p).b, thk.get_pixelv(cb + p).b, blend)
	var n := Vector3(-(thk.get_pixelv(ca + p + Vector2i(1, 0)).r - thk.get_pixelv(ca + p - Vector2i(1, 0)).r) * 26.0,
		(thk.get_pixelv(ca + p + Vector2i(0, 1)).r - thk.get_pixelv(ca + p - Vector2i(0, 1)).r) * 26.0, 0.5).normalized()
	var lit := 0.25 + 0.55 * maxf(n.dot(Vector3(0.45, 0.70, 0.55).normalized()), 0.0) + thk.get_pixelv(ca + p).g * 0.2
	var u := Vector2(p) / float(w)
	var billow := 0.5 + 0.5 * noise.get_noise_2d(u.x * 6.0 + age_s * 0.6 + side * 3.7, u.y * 6.0 - age_s * 0.9)
	var edge_n := 0.5 + 0.5 * edge.get_noise_2d(u.x * 13.0 - age_s * 1.3 + side * 5.3, u.y * 13.0 + age_s * 1.7)
	var rgb_a := _shade(r8, d, keep, lit, (u - Vector2(0.5, 0.5)).length(), age_s, life, hold, billow, edge_n, side)
	return Color(rgb_a.r, rgb_a.g, rgb_a.b, clampf(rgb_a.a * fade * swell, 0.0, 1.0))


func _vivid(heat: float, g := 1.0, lift_on := false) -> Color:
	var c := ramp.gradient.sample(clampf(heat, 0.0, 1.0)) * g
	var m := maxf(c.r, 0.0001)
	var v := Color(m, m * pow(clampf(c.g / m, 0.0, 1.0), PILOT.SPLIT_VIVID), m * pow(clampf(c.b / m, 0.0, 1.0), PILOT.SPLIT_VIVID))
	var lc := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
	var lv := v.r * 0.2126 + v.g * 0.7152 + v.b * 0.0722
	var lift := clampf(lc / maxf(lv, 0.0001), 1.0, PILOT.SPLIT_VIVID_LIFT) if lift_on else 1.0
	return Color(v.r * lift, v.g * lift, v.b * lift)


func _shade(r8: bool, d: float, keep: float, lit: float, r: float, t: float, life: float, hold: float,
		billow: float, edge_n: float, side: float) -> Color:
	var ridge := smoothstep(0.11, 0.43, keep)
	var cool := smoothstep(0.13, 0.25, minf(t, 0.15))
	var hot_open := smoothstep(0.26, 0.52, keep) * (1.0 - smoothstep(0.03 if r8 else 0.04, 0.11 if r8 else 0.13, r)) \
		* (1.0 - smoothstep(0.09, 0.15, t))
	var heart_r := lerpf(0.10, 0.05, smoothstep(0.15, 0.40, t))
	var hot_late := smoothstep(0.40, 0.52, keep) * (1.0 - smoothstep(heart_r * 0.40, heart_r, r)) \
		* smoothstep(0.11, 0.17, t) * (1.0 - smoothstep(0.30, 0.42, t)) * (1.0 - side)
	var glow_r := lerpf(0.16, 0.10, smoothstep(0.15, 0.45, t))
	var glow := smoothstep(0.30, 0.46, keep) * (1.0 - smoothstep(glow_r * 0.45, glow_r, r)) \
		* smoothstep(0.11, 0.17, t) * (1.0 - smoothstep(0.36, 0.50, t)) * lerpf(1.0, 0.70, side) if r8 else 0.0
	var burn := 1.0 - smoothstep(0.38, hold, t)
	var flame := _vivid(lerpf(0.30, 0.60, ridge), lerpf(0.60, 1.30, ridge))
	var embers := _vivid(0.28, 0.36 * ridge)
	var tongue := _vivid(lerpf(0.38, 0.62, ridge) * lerpf(0.82, 1.0, burn),
		(lerpf(PILOT.SPLIT_TONGUE_GAIN[0], PILOT.SPLIT_TONGUE_GAIN[1], ridge) if r8 else lerpf(0.70, 1.20, ridge)) * lerpf(0.65, 1.0, burn), r8)
	var cf := flame.lerp(embers, cool).lerp(tongue, smoothstep(0.15, 0.22, t))
	cf = cf.lerp(_vivid(0.80, PILOT.SPLIT_GLOW_GAIN, true), glow * 0.85)
	cf = cf.lerp(ramp.gradient.sample(1.0) * 1.6, hot_late)
	var white := ramp.gradient.sample(1.0) * 2.4
	var open := _vivid(0.85, 2.0).lerp(white, smoothstep(0.44, 0.60, keep)) if r8 else white
	var fire := cf.lerp(open, hot_open) * gain
	var fd := d * lerpf(0.68, 1.32, edge_n) if r8 else d
	var tongues := (smoothstep(0.12, 0.30, fd) if r8 else smoothstep(0.10, 0.34, d)) * lerpf(0.34, 1.0, ridge)
	var held := smoothstep(0.23, 0.30, fd) * smoothstep(0.26, 0.36, keep) if r8 \
		else smoothstep(0.20, 0.34, d) * smoothstep(0.26, 0.38, keep)
	var fire_a := maxf(maxf(lerpf(tongues, held, smoothstep(0.15, 0.24, t)), hot_open * 0.9), hot_late * 0.9)
	var timing := smoothstep(0.10, 0.18, t) * (1.0 - smoothstep(0.45, life, t))
	var soot_a: float
	if r8:
		soot_a = smoothstep(PILOT.SPLIT_SOOT_FROM, PILOT.SPLIT_SOOT_FULL, d) * lerpf(PILOT.SPLIT_SOOT_BILLOW, 1.0, billow) \
			* (1.0 - smoothstep(PILOT.SPLIT_SOOT_REACH - 0.10, PILOT.SPLIT_SOOT_REACH, r)) * timing * PILOT.SPLIT_SOOT_ALPHA
	else:
		soot_a = smoothstep(0.05, 0.16, d + (billow - 0.5) * 0.22) * (1.0 - smoothstep(0.24, 0.36, r)) * timing * 0.80
	var relief := clampf(lit * lerpf(0.70, 1.20, billow), 0.0, 1.0)
	var soot := Color(PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK, PILOT.SPLIT_SOOT_DARK).lerp(
		Color(PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT, PILOT.SPLIT_SOOT_LIT), relief * relief) * Color(1.0, 0.92, 0.86) \
		* gain * lerpf(1.0, 0.65, smoothstep(0.45, 0.85, d)) + _vivid(0.30, 0.14) * (gain * smoothstep(0.20, 0.30, keep) * burn)
	var cover := fire_a + soot_a * (1.0 - fire_a)
	var rgb := (fire * fire_a + soot * (soot_a * (1.0 - fire_a))) / maxf(cover, 0.0001)
	return Color(rgb.r, rgb.g, rgb.b, cover)
