extends SceneTree
# Issue 3939 proof sheet (windowed, one frame on the GPU; not headless, the dummy renderer has no pixels):
#   Godot_v4.7.2-stable_win64_console.exe --path godot --script <abs path>/crest_proof.gd -- <abs out png> <abs refs dir>
# Row 1 Ryan's six references, row 2 the SVGs loaded through Godot at 256 px on #181e26, row 3 the tab size (32 px) on
# #222933 at the unselected 0.85 and selected 1.0 alpha, row 4 ui/career/crest.gd for all six (lit and dim) plus a medal,
# row 5 the 32 px tab crests magnified 3x (nearest) so the pixels can be checked. Also writes <out>_720.png.

const IDS := ["voidsworn", "hegemony", "ithar", "corsair", "chorus", "deathless"]
const NAMES := {"voidsworn": "Sunward Crusade", "hegemony": "Meridian Directorate", "ithar": "Glasswrights",
	"corsair": "Ashfall Hullbreakers", "chorus": "The Chorus", "deathless": "Eclipse"}
const COL := 280
const PAD := 20
const W := PAD * 2 + COL * 6 + 150
const H := 1000
var out := ""
var refs := ""


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	out = args[0] if args.size() > 0 else "user://crest_proof.png"
	refs = args[1] if args.size() > 1 else ""
	root.size = Vector2i(W, H)
	DisplayServer.window_set_size(Vector2i(W, H))
	_build.call_deferred()


func _rect(pos: Vector2, sz: Vector2, c: Color) -> void:
	var r := ColorRect.new()
	r.position = pos; r.size = sz; r.color = c
	root.add_child(r)


func _label(text: String, pos: Vector2, fs := 15, c := Color("#c9d1db")) -> void:
	var l := Label.new()
	l.text = text; l.position = pos
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", c)
	root.add_child(l)


func _tex(t: Texture2D, pos: Vector2, side: float, a := 1.0) -> void:
	var tr := TextureRect.new()
	tr.texture = t
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tr.position = pos; tr.size = Vector2(side, side)
	tr.modulate = Color(1, 1, 1, a)
	root.add_child(tr)


func _build() -> void:
	_rect(Vector2.ZERO, Vector2(W, H), Color("#0e1218"))
	var Crest = load("res://ui/career/crest.gd")
	var y := 8.0
	_label("Issue 3939 faction logos: Ryan's reference (row 1), Godot render 256 px (row 2), 32 px tab (row 3), career/crest.gd (row 4), 32 px tabs x3 (row 5)", Vector2(PAD, y), 16, Color("#e4e9ef"))
	y = 40.0
	for i in IDS.size():
		var id: String = IDS[i]
		var x := PAD + i * COL
		_label("faction_%s  (%s)" % [id, NAMES[id]], Vector2(x, y), 13)
		# row 1: reference
		var img := Image.load_from_file(refs.path_join("ref_%s.png" % id)) if refs != "" else null
		if img != null:
			_tex(ImageTexture.create_from_image(img), Vector2(x + 2, y + 22), 256)
		# row 2: 256 px on #181e26
		var t: Texture2D = load("res://portraits/crests/faction_%s.svg" % id)
		_rect(Vector2(x + 2, y + 290), Vector2(256, 256), Color("#181e26"))
		_tex(t, Vector2(x + 2, y + 290), 256)
		# row 3: 32 px tabs on #222933, unselected 0.85 and selected 1.0
		_rect(Vector2(x + 2, y + 560), Vector2(256, 56), Color("#222933"))
		_tex(t, Vector2(x + 40, y + 572), 32, 0.85)
		_tex(t, Vector2(x + 150, y + 572), 32, 1.0)
		_label("0.85", Vector2(x + 78, y + 578), 12, Color("#8a94a2"))
		_label("1.0", Vector2(x + 188, y + 578), 12, Color("#8a94a2"))
		# row 4: career crest, lit and dim
		_rect(Vector2(x + 2, y + 630), Vector2(256, 120), Color("#141a22"))
		for d in 2:
			var c = Crest.new()
			c.fac = id; c.dim = d == 1
			c.position = Vector2(x + 20 + d * 128, y + 642); c.size = Vector2(96, 96)
			root.add_child(c)
		_label("lit            dim", Vector2(x + 58, y + 732), 11, Color("#8a94a2"))
	# the medal (fac == "") stays a ringed glyph, lit and dim
	var mx := PAD + 6 * COL
	_label("medal fac=\"\" V", Vector2(mx, y), 13)
	_rect(Vector2(mx, y + 630), Vector2(140, 250), Color("#141a22"))
	for d in 2:
		var m = Crest.new()
		m.glyph = "V"; m.col = Color("#d0a64b"); m.dim = d == 1
		m.position = Vector2(mx + 22, y + 642 + d * 120); m.size = Vector2(96, 96)
		root.add_child(m)
	for _i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	var shot := root.get_texture().get_image()
	shot.convert(Image.FORMAT_RGBA8)
	# row 5: the 32 px tab crests, unselected 0.85 and selected 1.0, magnified 3x nearest-neighbour from the real frame
	shot = shot.get_region(Rect2i(0, 0, W, H))
	var y5 := int(y) + 770
	for i in IDS.size():
		var x := PAD + i * COL
		for j in 2:
			var crop := shot.get_region(Rect2i(x + (40 if j == 0 else 150) - 4, int(y) + 572 - 4, 40, 40))
			crop.resize(120, 120, Image.INTERPOLATE_NEAREST)
			shot.blit_rect(crop, Rect2i(0, 0, 120, 120), Vector2i(x + 6 + j * 132, y5))
	# a copy no taller than 720 px for Ryan (R556)
	var small := shot.duplicate()
	small.resize(int(W * 720.0 / H), 720, Image.INTERPOLATE_LANCZOS)
	small.save_png(out.get_basename() + "_720.png")
	shot.save_png(out)
	print("saved ", out, " ", shot.get_size())
	quit(0)
