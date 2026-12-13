extends SceneTree
# Issue 3062 (taking over issue 3020's last five Neon boxes): the pure-black (#000000) share inside named boxes of a
# look_bench frame, the number neon_boxes.txt gave for runs 4 and 5 (pc-out-3020r5). Usage:
#   godot --headless --script res://bench/black_box_share.gd -- <frame.png> <name>:<x0>:<y0>:<x1>:<y1> [...]
# Prints one line per box: "BLACK_BOX <name> <percent> <black px>/<box px>" (the box is x0..x1-1, y0..y1-1, clipped to the
# frame), or "BLACK_BOX <name> MISSING" when the frame cannot be read. Exit 0 when every box was measured, else 1.
# An optional "max:<n>" right after the frame counts a pixel as black when its brightest channel is at most n (Neon's
# "max RGB <= 4" for the r2 hulk rows) instead of exactly #000000.


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() < 2:
		print("usage: black_box_share.gd -- <frame.png> <name>:<x0>:<y0>:<x1>:<y1> ...")
		quit(2)
		return
	var img := Image.load_from_file(a[0]) if FileAccess.file_exists(a[0]) else null
	var ok := img != null and not img.is_empty()
	if ok:
		img.convert(Image.FORMAT_RGBA8)
	var first := 1
	var limit := 0
	if a.size() > 2 and a[1].begins_with("max:"):
		limit = clampi(int(a[1].substr(4)), 0, 255)
		first = 2
	for i in range(first, a.size()):
		# colons, not "=" or ",": cmd splits batch arguments on those
		var parts := a[i].split(":")
		var name := parts[0]
		var xy := parts.slice(1) if parts.size() == 5 else PackedStringArray()
		if not ok or xy.size() != 4:
			print("BLACK_BOX %s MISSING" % name)
			ok = false if xy.size() != 4 else ok
			continue
		var x0 := clampi(int(xy[0]), 0, img.get_width())
		var y0 := clampi(int(xy[1]), 0, img.get_height())
		var x1 := clampi(int(xy[2]), x0, img.get_width())
		var y1 := clampi(int(xy[3]), y0, img.get_height())
		var black := 0
		for y in range(y0, y1):
			for x in range(x0, x1):
				var c := img.get_pixel(x, y)
				if maxi(c.r8, maxi(c.g8, c.b8)) <= limit:
					black += 1
		var total := maxi((x1 - x0) * (y1 - y0), 1)
		print("BLACK_BOX %s %.2f %d/%d" % [name, 100.0 * black / total, black, total])
	quit(0 if ok else 1)
