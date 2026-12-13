extends SceneTree
# Issue 3062 run 3 (Neon r2 note 3): how much the right pane of a battle_post_fx_bench sheet differs from the left inside one
# box, the box given in left-pane pixels. Usage:
#   godot --headless --script res://bench/pane_diff.gd -- <sheet.png> <pane width> <name>:<x0>:<y0>:<x1>:<y1>
# Prints "PANE_DIFF <name> mean <m> over5 <px>/<box px> max <v>" (per-pixel largest channel difference, 0 to 255), or
# "PANE_DIFF <name> MISSING". Exit 0 when measured, else 1.


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var img := Image.load_from_file(a[0]) if a.size() >= 3 and FileAccess.file_exists(a[0]) else null
	var parts := a[2].split(":") if a.size() >= 3 else PackedStringArray()
	if img == null or img.is_empty() or parts.size() != 5:
		print("PANE_DIFF %s MISSING" % (parts[0] if parts.size() > 0 else "?"))
		quit(1)
		return
	img.convert(Image.FORMAT_RGBA8)
	var w := int(a[1])
	var x0 := clampi(int(parts[1]), 0, w)
	var y0 := clampi(int(parts[2]), 0, img.get_height())
	var x1 := clampi(int(parts[3]), x0, w)
	var y1 := clampi(int(parts[4]), y0, img.get_height())
	var total := 0.0
	var over := 0
	var top := 0
	for y in range(y0, y1):
		for x in range(x0, x1):
			if x + w >= img.get_width():
				continue
			var l := img.get_pixel(x, y)
			var r := img.get_pixel(x + w, y)
			var d := maxi(absi(l.r8 - r.r8), maxi(absi(l.g8 - r.g8), absi(l.b8 - r.b8)))
			total += d
			over += 1 if d > 5 else 0
			top = maxi(top, d)
	var n := maxi((x1 - x0) * (y1 - y0), 1)
	print("PANE_DIFF %s mean %.3f over5 %d/%d max %d" % [parts[0], total / n, over, n, top])
	quit(0)
