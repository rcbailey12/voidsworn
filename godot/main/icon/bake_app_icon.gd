extends SceneTree
# Issue 4287: the Windows app icon and the boot splash, drawn from the game's own crest art (no outside files).
# The Hollow Sun mark is the rising sun of the Sunward crest (portraits/crests/faction_voidsworn.svg): its nine rays,
# mirrored below the horizon to close the ring, around a hollow disc in the crest's own ember. The mark is read out of
# the crest file each time, so it can only hold shapes the crest has.
#   godot --headless --path godot --script res://main/icon/bake_app_icon.gd
# Writes app_icon.ico (Explorer, the taskbar and the exported EXE), app_icon.png (config/icon) and boot_splash.png next
# to this script. It is a build tool: export_presets.cfg keeps it out of the package.

const CREST := "res://portraits/crests/faction_voidsworn.svg"
const OUT := "res://main/icon/"
const SIZES := [16, 24, 32, 48, 64, 128, 256]
const SMALL := 32                      # at this size and below: the long rays only, drawn heavier
const PLATE := "#0d0c0b"
const PLATE_EDGE := "#3a2a1a"
const CENTRE := Vector2(256.0, 262.0)  # the sun's centre in the crest
const RAY_COUNT := 9
const SPLASH := 512


func _init() -> void:
	var ok := _bake()
	print("APP_ICON ", "WROTE " + OUT if ok else "FAIL")
	quit(0 if ok else 1)


# The crest's rays (every pale triangle above the horizon), each as its three points around the sun's centre.
static func crest_rays() -> Array:
	var rays := []
	var re := RegEx.create_from_string('<path d="M([0-9. ]+) L([0-9. ]+) L([0-9. ]+) Z" fill="#e4e9ef"/>')
	for m in re.search_all(FileAccess.get_file_as_string(CREST)):
		var tri := PackedVector2Array()
		for i in [1, 2, 3]:
			var xy := m.get_string(i).split(" ", false)
			tri.append(Vector2(float(xy[0]), float(xy[1])) - CENTRE)
		rays.append(tri)
	return rays


static func _tri(tri: PackedVector2Array, flip: bool, widen: float) -> String:
	# widen spreads a ray's foot across its own axis, for the sizes where the crest's ray is under a pixel
	var tip := 0
	for i in 3:
		if tri[i].length() > tri[tip].length():
			tip = i
	var foot := (tri[(tip + 1) % 3] + tri[(tip + 2) % 3]) * 0.5
	# The crest's two horizon rays are half rays as tall as a whole one, so with their mirror they would come out double.
	# This brings the joined pair back to the width of the upright ray.
	var tall := widen / (1.0 + widen) if absf(tri[tip].y) < 0.5 else 1.0
	var pts := PackedStringArray()
	for i in 3:
		var p := (tri[i] if i == tip else foot + (tri[i] - foot) * widen) * Vector2(1.0, tall)
		pts.append("%.2f %.2f" % [p.x, -p.y if flip else p.y])
	if flip:
		pts.reverse()   # a mirrored ray keeps its winding, so the two halves of a horizon ray join instead of cancelling
	return "M" + " L".join(pts) + " Z"


# The mark around 0,0. Its longest ray reaches 206 in crest units.
static func mark(small: bool) -> String:
	var pale := ""
	for tri: PackedVector2Array in crest_rays():
		var reach := 0.0
		for p in tri:
			reach = maxf(reach, p.length())
		if small and reach < 170.0:
			continue
		for flip in [false, true]:
			pale += _tri(tri, flip, 2.2 if small else 1.25) + " "
	var hollow := 58.0 if small else 70.0
	return ('<path d="%s" fill="#e4e9ef"/><circle r="94" fill="#d89038"/><circle cx="%.1f" cy="%.1f" r="%.1f" fill="%s"/>'
		% [pale, 6.0, -9.0, hollow, PLATE])


static func icon_svg(px: int) -> String:
	var small := px <= SMALL
	var s := 1.14 if small else 1.12
	# a square plate with the interface's cut corners
	return ('<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">'
		+ '<path d="M72 8 H440 L504 72 V440 L440 504 H72 L8 440 V72 Z" fill="%s" stroke="%s" stroke-width="%d"/>' % [PLATE, PLATE_EDGE, 16 if small else 8]
		+ '<g transform="translate(256 256) scale(%.3f)">%s</g></svg>' % [s, mark(small)])


static func splash_svg() -> String:
	return ('<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">'
		+ '<g transform="translate(256 256) scale(0.86)">%s</g></svg>' % mark(false))


# Drawn at eight times the size and halved three times, so thin rays keep their weight at 16 px.
static func raster(svg: String, px: int) -> Image:
	var im := Image.new()
	if im.load_svg_from_string(svg, float(px) * 8.0 / 512.0) != OK or im.get_width() != px * 8:
		return null
	im.convert(Image.FORMAT_RGBA8)
	im.premultiply_alpha()
	for i in 3:
		im.shrink_x2()
	for y in px:
		for x in px:
			var c := im.get_pixel(x, y)
			if c.a > 0.0:
				im.set_pixel(x, y, Color(minf(c.r / c.a, 1.0), minf(c.g / c.a, 1.0), minf(c.b / c.a, 1.0), c.a))
	return im


# One ICO picture: a 32-bit bottom-up bitmap with its (unused) mask, or a PNG for the 256 px one, as Windows expects.
static func _ico_picture(im: Image) -> PackedByteArray:
	var px := im.get_width()
	if px >= 256:
		return im.save_png_to_buffer()
	var b := StreamPeerBuffer.new()
	for v in [40, px, px * 2]:
		b.put_32(v)
	b.put_16(1)
	b.put_16(32)
	for v in [0, px * px * 4, 0, 0, 0, 0]:
		b.put_32(v)
	for y in range(px - 1, -1, -1):
		for x in px:
			var c := im.get_pixel(x, y)
			for v in [c.b8, c.g8, c.r8, c.a8]:
				b.put_u8(v)
	var mask := PackedByteArray()
	mask.resize(int(ceil(px / 32.0)) * 4 * px)
	b.put_data(mask)
	return b.data_array


static func ico(images: Array) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	for v in [0, 1, images.size()]:
		b.put_u16(v)
	var pictures := images.map(func(im: Image) -> PackedByteArray: return _ico_picture(im))
	var at := 6 + 16 * images.size()
	for i in images.size():
		var px: int = images[i].get_width()
		for v in [px % 256, px % 256, 0, 0]:
			b.put_u8(v)
		b.put_u16(1)
		b.put_u16(32)
		b.put_u32(pictures[i].size())
		b.put_u32(at)
		at += pictures[i].size()
	for p: PackedByteArray in pictures:
		b.put_data(p)
	return b.data_array


func _bake() -> bool:
	if crest_rays().size() != RAY_COUNT:
		printerr("bake_app_icon: the crest should have %d rays, found %d" % [RAY_COUNT, crest_rays().size()])
		return false
	var images := []
	for px: int in SIZES:
		var im := raster(icon_svg(px), px)
		if im == null:
			printerr("bake_app_icon: could not draw the %d px icon" % px)
			return false
		images.append(im)
	var splash := raster(splash_svg(), SPLASH)
	return (splash != null and _write("boot_splash.png", splash.save_png_to_buffer())
			and _write("app_icon.png", images.back().save_png_to_buffer()) and _write("app_icon.ico", ico(images)))


func _write(file: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(OUT + file, FileAccess.WRITE)
	if f == null:
		printerr("bake_app_icon: could not write %s" % file)
		return false
	f.store_buffer(bytes)
	return not bytes.is_empty() and f.get_error() == OK
