extends SceneTree
# Issue 3120: the P1 galaxy plate must never draw a rectangle. Ryan's Dec 6 playtest saw the galaxy as a
# superimposed box. Causes: the bake framed the disc so tight that its halo still glowed at the export edge, cut by
# a box mask, and the sky shader's pow(rgb, 0.78) lifted that faint edge. Checks: every exported size is exactly
# black and clear in its outer 3% ring, the halo fades in steps inside the inscribed ellipse, and the shader keeps
# linear light with an elliptical mask and a small warp.

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const RING := 0.03

var failures := 0


func _init() -> void:
	GUARD.arm(self, "galaxy_edge_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _plate(path: String) -> void:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	_check(img != null and not img.is_empty(), "%s loads" % path.get_file())
	if img == null or img.is_empty():
		return
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	var bx := ceili(w * RING)
	var by := ceili(h * RING)
	var edge := 0.0
	for y in h:
		var in_band := y < by or y >= h - by
		for x in w:
			if not in_band and x >= bx and x < w - bx:
				continue
			var c := img.get_pixel(x, y)
			edge = maxf(edge, maxf(maxf(c.r, c.g), maxf(c.b, c.a)))
	# Mean brightness on ellipses inscribed in the plate: a soft halo steps down to near black.
	var rings := [0.0, 0.0, 0.0]
	var half := Vector2(w - 1, h - 1) * 0.5
	for i in 72:
		var axis := Vector2.from_angle(TAU * float(i) / 72.0)
		for j in rings.size():
			var c := img.get_pixelv(Vector2i((Vector2.ONE + axis * [0.45, 0.60, 0.75][j]) * half))
			rings[j] += maxf(c.r, maxf(c.g, c.b)) / 72.0
	print("%s: outer %d%% ring peak %.4f, halo rings %.4f %.4f %.4f" % [path.get_file(), roundi(RING * 100.0), edge, rings[0], rings[1], rings[2]])
	_check(edge == 0.0, "%s: the outer ring must be exactly (0, 0, 0, 0), found %.4f" % [path.get_file(), edge])
	_check(rings[0] > rings[1] * 1.5 and rings[1] > rings[2] * 1.5 and rings[2] > 0.002,
		"%s: the halo must fade in steps inside the ellipse (%.4f, %.4f, %.4f)" % [path.get_file(), rings[0], rings[1], rings[2]])


func _run() -> void:
	for size in [2048, 1024, 512]:
		_plate("res://world/sky/p1_galaxy_%d.png" % size)
	var sh: String = SKY.SKY_PREVIEW
	_check(not sh.contains("pow(max(gs.rgb"), "the sky shader must not lift the plate's faint light with pow()")
	_check(not sh.contains("min(inner.x, inner.y)"), "the sky shader must not clip the plate with a box")
	_check(sh.contains("float radial_mask = fray * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0)));"),
		"the sky shader clips the plate with its inscribed ellipse")
	_check(not sh.contains("(0.14 * rim)"), "the rim warp stays small so it never samples the clamped edge")
	_check(SKY.GALAXY_WIDTH_MIN_DEG >= 12.0 and SKY.GALAXY_WIDTH_MAX_DEG <= 14.0,
		"the plate stays 12 to 14 degrees wide (Ryan Dec 7, medium) (now %.1f to %.1f)" % [SKY.GALAXY_WIDTH_MIN_DEG, SKY.GALAXY_WIDTH_MAX_DEG])
	var hw := deg_to_rad(SKY.GALAXY_WIDTH_MAX_DEG * 0.5)
	_check(is_equal_approx(SKY.galaxy_support_radius(hw, hw * 0.5), asin(hw * 1.02)),
		"the shader cone just encloses the ellipse's long half-axis")
	print("galaxy_edge_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
