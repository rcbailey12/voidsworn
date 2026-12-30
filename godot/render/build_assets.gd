extends SceneTree
# Builds the game's ships, rocks and backdrop into Godot resources with GPU-compressed textures, once, so the game loads
# fast (no runtime glTF or WebP decoding). Run headless from the project folder:
#   godot --headless --path godot --script res://render/build_assets.gd -- --repo <folder with hulls_hi/ hulls/ rocks_hi/>
#       [--hi <folder with the 8K flagship .glb files>] [--env <folder with sky_deadstar_8k.png>] [--force]
# Writes res://gen/hulls/<code>.res (a Mesh with its material), res://gen/hi/<code>.scn (the 8K flagships as scenes),
# res://gen/rocks/<code>.res, res://gen/sky.res and res://gen/manifest.json. Textures are mipmapped and compressed
# (S3TC/RGTC) so the GPU reads them as they are.
# Issue 592: --ships-only refreshes only the ship cache (gen/ships, gen/damage, gen/wreck and the manifest's "ships") from
# assets/ships: the recipe's stage 7 install runs it, so the game reads a newly installed hull, never the cached old one, and an
# old hull's damage and wreck entries go with it. --gen DIR and --ships DIR move the cache and the ship folders (the install
# test, render/test/install_refresh_check.gd, runs in user://).
# Issue 4043: the A4 ship scenes point at one shared texture pool, gen/tex/<sha256_20>_<n|c>.res, keyed by the exact
# image the encoder gets, so a map two hulls share is compressed once, packed once and uploaded once. The scenes hold an
# ExtResource to it instead of inline megabytes. VS_SHARED_SHIP_TEX=0 writes the old inline scenes. A gen/hi max-detail
# scene whose code has an A4 ship folder is never built and, once that ship's scene is current, removed: ShipView loads
# gen/ships first, so it was never drawn. VS_PRUNE_SUPERSEDED_HI=0 keeps them.

const HT := preload("res://render/hull_table.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: the gen cache records the old faction stem
const GRAPH := preload("res://main/ship_export_graph.gd")
const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SHIELD_CACHE := preload("res://fx/fx_shield_cache.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const SKEEP := preload("res://render/shader_keep.gd")
# bump when the generated files change shape; tools/pc/play_godot.bat rebuilds when gen\v<N>.txt is missing
const GEN_VERSION := 3
const ALBEDO_MEAN_VER := 1
const SHIP_LOD_VER := 1
const SHIP_TEX_VER := 2   # Issue 4978: 4K hull ORM and 2K exterior emission
const SHADER_BANK_VER := 1
# Issue 4372: how a ship map's smaller mip levels are made. Colour averages light, not sRGB bytes, and roughness takes up
# the relief its normal map loses (Toksvig). It is in the pool key of both and in every ship row: a hull built before it
# rebuilds once, because its source stamp alone would keep the old maps for good.
# Issue 5018: bump to 2 so sRGB BC7/S3TC maps re-encode with Image.COMPRESS_SOURCE_SRGB and never reuse generic pool keys.
const TEX_MIP_VER := 2
# Issue 4169 (issue 3065 Layer 1): hull plate tone and soot in COLOR_0 (bake_plates). Bump the version when the method
# changes; a number in PLATES shifts _plate_sig by itself. Per faction:
#   span         how far the darkest plate sits under the paint (1 - span .. 1.0, linear). Most plates stay near 1, so a
#                hull keeps its brightness: the redrawn grain maps gave back what the plates take (issue 362's Eclipse floor)
#   drive, gun   how much soot darkens the plating at an engine mouth and at a muzzle
# Chorus hulls are grown, not plated: no row, so they keep no COLOR_0 at all. Glass takes a breath of both.
const PLATE_BAKE_VER := 1
const MICRO_BAKE_VER := 1   # issue 4396: bump when bake_micro_arrays() makes different arrays from the same tiles
const PLATES := {
	"sunward": {"span": 0.14, "drive": 0.24, "gun": 0.18},
	"meridian": {"span": 0.12, "drive": 0.18, "gun": 0.14},
	"hullbreakers": {"span": 0.14, "drive": 0.28, "gun": 0.22},
	"glasswrights": {"span": 0.05, "drive": 0.06, "gun": 0.05},
	"eclipse": {"span": 0.08, "drive": 0.10, "gun": 0.10},
}
const PLATE_CREASE := 0.8        # cos 37 degrees: a sharper fold between two faces is a cut plate edge (a round barrel is not)
const PLATE_THIN_U := 0.10       # a face strip narrower than this (a chamfer, a lip) takes its body's tone
const PLATE_MIRROR_TOL := 0.004  # share of the ship's length two mirrored plates may sit apart (R256)
const SOOT_DRIVE_U := 1.1        # soot reach from an engine mouth, game units
const SOOT_GUN_U := 0.45         # and from a muzzle

var repo := ""
var hi_dir := ""
var env_dir := ""
var force := false
var max_s := 0.0            # --max-seconds N: stop starting new items after N seconds (the next run carries on)
var t_start := 0
var out_of_time := false
var manifest := {"hulls": {}, "hi": {}, "rocks": {}, "sky": "", "ships": {}}
var ships_only := false
var if_needed := false
var shaders_only := false
var gen_root := "res://gen"
var ships_base := "res://assets/ships"
var detail_dir := LOOK.DETAIL_DIR
var start_manifest_ok := false   # issue 3081: the run began from a readable manifest (the stale-part prune needs it)
var micro_owed := false   # issue 4396: bake_micro_arrays() left a faction without good arrays, by failing or by running out of time
var import_failures: Array = []   # issue 3081: hulls or parts this run could not import (any one stops the prune)
var shared_tex := OS.get_environment("VS_SHARED_SHIP_TEX") != "0"   # issue 4043: A4 ship maps in gen/tex
var ship_tex_ver := 0 if OS.get_environment("VS_SHIP_TEX_CAP") == "0" else SHIP_TEX_VER
var prune_hi := OS.get_environment("VS_PRUNE_SUPERSEDED_HI") != "0"   # issue 4043: gen/hi scenes gen/ships replaces
var bake_look_v4 := OS.get_environment("VS_BAKE_LOOK_V4") != "0"   # issue 4108: offline LOOK.hull() + room bake
var bake_shields_v4 := OS.get_environment("VS_BAKE_SHIELDS_V4") != "0"   # issue 4108: offline gen/shields/*.res bake
var tex_fresh := {}   # pool files this run wrote: a --force run rewrites each one once, then shares it
var _stamps := {}   # code -> source stamp, hashed once a run
var _ship_specs := {}   # code -> manifest row from ships_base/manifest.json
var _detail_cache := {}   # detail_fac -> [grain_tex, normal_tex, alpha, grain_file, normal_file]
var _albedo_mean_cache := {}   # albedo texture path/id -> precomputed Color mean (issue 1542)
static var library_only := false   # not GPU: lets tests instantiate helper methods without running _init() build


func _init() -> void:
	if library_only:
		return
	var a := OS.get_cmdline_user_args()
	var repo_explicit := false
	var ships_explicit := false
	var i := 0
	while i < a.size():
		match a[i]:
			"--repo": repo = a[i + 1]; repo_explicit = true; i += 1
			"--hi": hi_dir = a[i + 1]; i += 1
			"--env": env_dir = a[i + 1]; i += 1
			"--force": force = true
			"--max-seconds": max_s = float(a[i + 1]); i += 1
			"--ships-only": ships_only = true
			"--upgrade-v4": ships_only = true
			"--if-needed": if_needed = true
			"--shaders-only": shaders_only = true
			"--gen": gen_root = a[i + 1]; i += 1
			"--ships": ships_base = a[i + 1]; ships_explicit = true; i += 1
			"--detail": detail_dir = a[i + 1]; i += 1
		i += 1
	if if_needed and ships_explicit and not repo_explicit and hi_dir == "" and env_dir == "":
		ships_only = true
	if repo == "":
		repo = ProjectSettings.globalize_path("res://").get_base_dir().get_base_dir()
	var t0 := Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root))
	if shaders_only:
		var summary := _build_shader_bank()
		quit(0 if bool(summary.get("ok", false)) else 1)
		return
	t_start = Time.get_ticks_msec()
	_start_manifest(_read_json(gen_root.path_join("manifest.json")))
	if ships_only:
		quit(_refresh_ships())
		return
	# Invalidate any previous completion before saving incremental progress.
	manifest["complete"] = false
	manifest.erase("ships_refresh")   # this run certifies the whole build itself
	if not _save_manifest():
		quit(1)
		return
	for d in ["hulls", "hi", "rocks"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root.path_join(d)))
	var codes := {}
	for k in HT.AI_HULLS:
		codes[HT.AI_HULLS[k]] = true
	for code in codes:
		_build_hull(code)
	if hi_dir != "":
		for code in HT.HI_FILES:
			_build_hi(code)
	_build_a4_ships()
	_build_rocks()
	_build_sky()
	var sb_res := _build_shader_bank()
	if not bool(sb_res.get("ok", false)):
		import_failures.append("shader_bank")
	# the A3 asteroid field placements (seed 7), used as backdrop dressing round the board (render/backdrop.gd)
	for p in [env_dir.path_join("asteroids.json"), repo.path_join("contrib/opus/enginetest/assets/env/asteroids.json")]:
		if p != "" and FileAccess.file_exists(p):
			var field_path := gen_root.path_join("asteroids.json")
			var af := FileAccess.open(field_path, FileAccess.WRITE)
			af.store_string(FileAccess.get_file_as_string(p))
			af.close()
			manifest["field"] = field_path
			break
	manifest["version"] = GEN_VERSION
	if out_of_time or manifest.has("next_ship") or not import_failures.is_empty():
		_save_manifest()
		print("[assets] incomplete: run again to finish (progress kept), failed imports: ", import_failures)
		quit(2)
		return
	manifest["complete"] = true
	if not _save_manifest():
		quit(1)
		return
	var vf := FileAccess.open(gen_root.path_join("v%d.txt" % GEN_VERSION), FileAccess.WRITE)
	if vf == null or not vf.store_string("built"):
		quit(1)
		return
	vf.close()
	print("[assets] done in %.1f s: %d hulls, %d max-detail, %d rocks, sky %s" % [(Time.get_ticks_msec() - t0) / 1000.0,
		manifest["hulls"].size(), manifest["hi"].size(), manifest["rocks"].size(), manifest["sky"] != ""])
	quit(0)


# The manifest this run works on, from the one on disk (null when there is none that can be read).
func _start_manifest(old: Variant) -> void:
	start_manifest_ok = old is Dictionary
	if not start_manifest_ok:
		return
	if not force:
		manifest = old
		for k in ["hulls", "hi", "rocks", "ships"]:
			if not manifest.has(k):
				manifest[k] = {}
		return
	if ships_only:
		# --ships-only --force resets only "ships", "micro" and any sliced resume cursor; keep all other manifest entries (including hi and sky_v).
		manifest = old.duplicate(true)
		manifest["ships"] = {}
		manifest.erase("next_ship")
		manifest.erase("next_ship_mip")
		for k in ["hulls", "hi", "rocks"]:
			if not (manifest.get(k) is Dictionary):
				manifest[k] = {}
	else:
		# Even a forced full rebuild keeps old hi rows until replacements succeed (or stay when prune_hi is off).
		var old_hi = old.get("hi")
		if old_hi is Dictionary:
			manifest["hi"] = old_hi
	# Issue 4396: every faction's arrays are owed again, also by a slice that stops before them. Emptied, never erased: the key
	# says this cache has micro-materials, so a library that has gone missing is a fault and not a folder that never had one.
	if old.has("micro"):
		manifest["micro"] = {}


# --ships-only: the exit code. The export reads "complete", so a finished build loses it on disk before the first ship file
# changes, and an interrupted run leaves a manifest no export accepts (issue 4372). "ships_refresh" remembers across slices
# that only the ships are owed: the run that finds every ship current gives "complete" back. A build that never finished
# has no such mark, and a ships-only run cannot certify it.
func _refresh_ships() -> int:
	if manifest.get("complete") == true and int(manifest.get("version", 0)) == GEN_VERSION:
		manifest["ships_refresh"] = true
	manifest["complete"] = false
	if not _save_manifest():
		return 1
	_build_a4_ships()
	_save_manifest()   # the resume cursor, before the shader bank takes its time
	var bank_ok := bool(_build_shader_bank().get("ok", false))
	if not bank_ok:
		import_failures.append("shader_bank")
	var owed := manifest.has("ships_refresh")
	var done := not out_of_time and not manifest.has("next_ship") and import_failures.is_empty()
	if done and owed:
		manifest.erase("ships_refresh")
		manifest["complete"] = true
	# 2 when a finished build or a hull already in the cache is left behind, whether this slice reached that hull or not. A
	# cache that was never finished and only waits for hulls it has never held keeps the 0 that stage 7's install check
	# (install_refresh_check.gd) holds it to. Micro-materials that could not be baked, or that this slice left for the next, are
	# never that case (issue 4396).
	var left := 0
	if not done and (owed or micro_owed or import_failures.has("ships_folder")
			or manifest["ships"].keys().any(func(code: String) -> bool: return not _ship_verified(code))):
		left = 2
	if not _save_manifest():
		return 1
	var where := gen_root.path_join("manifest.json")
	if done:
		print("[assets] ships refreshed: %d A4 ships in %s" % [manifest["ships"].size(), where])
		return 0
	# Every caller looks for the line above, so an unfinished run never prints it.
	print("[assets] ships incomplete: run again to finish (progress kept in %s), next ship: %s, failed imports: %s" % [where, manifest.get("next_ship", "none"), import_failures])
	return left if bank_ok else 1


# Artoo (PR 2689): a plain fallback hull bakes its faction finish into its material, so a finish-only change must refresh
# that hull even while GEN_VERSION stays current. The finish key is checked for the hull cache only; other caches pass "".
func _cached(table: Dictionary, code: String, out: String, finish := "") -> bool:
	if force or not table.has(code) or not FileAccess.file_exists(out) or int(table[code].get("v", 0)) < GEN_VERSION:
		return false
	return finish == "" or str(table[code].get("finish", "")) == finish


# Defer uncached items past the deadline and leave the version marker unset for the next run.
func _current(table: Dictionary, code: String, out: String, finish := "") -> bool:
	if _cached(table, code, out, finish):
		return true
	if max_s > 0.0 and (Time.get_ticks_msec() - t_start) / 1000.0 > max_s:
		out_of_time = true
		return true
	_save_manifest()
	return false


func _save_manifest() -> bool:
	var f := FileAccess.open(gen_root.path_join("manifest.json"), FileAccess.WRITE)
	if f == null or not f.store_string(JSON.stringify(manifest, "  ")):
		return false
	f.flush()
	return f.get_error() == OK


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _find(name: String) -> String:
	for d in ["hulls_hi", "hulls"]:
		var p := repo.path_join(d).path_join(name)
		if FileAccess.file_exists(p):
			return p
	return ""


# ---------------------------------------------------------------- textures

func _tex(path: String, normal := false, srgb := true) -> Texture2D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	var bytes := FileAccess.get_file_as_bytes(path)
	var err := ERR_FILE_UNRECOGNIZED
	if path.ends_with(".webp"):
		err = img.load_webp_from_buffer(bytes)
	elif path.ends_with(".png"):
		err = img.load_png_from_buffer(bytes)
	elif path.ends_with(".jpg"):
		err = img.load_jpg_from_buffer(bytes)
	if err != OK:
		push_warning("texture not loaded: " + path)
		return null
	return _compress(img, normal, srgb)


# The exact uncompressed image the encoder reads. The pool hashes this, so one key always means one compressed result.
static func _canonical(img: Image, cap := 0) -> void:
	if img.is_compressed():
		img.decompress()
	if img.has_mipmaps():
		img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8 and img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGBA8 if img.detect_alpha() != Image.ALPHA_NONE else Image.FORMAT_RGB8)
	_pad_to_blocks(img, cap)


# BC7 and BC5 store blocks of four. Image.compress() widens any other size itself, repeating the last row and column, but
# after the mips are made: each level is then a little off, and a 63 map gains a last level nobody filled (issue 4372). The
# same widening before the mips keeps level 0 as it always drew. One and two texel sides need none.
static func _pad_to_blocks(img: Image, cap := 0) -> void:
	var w := img.get_width()
	var h := img.get_height()
	# Align the first retained level too, so BC compression never pads after slicing.
	var block := 4 << _skip_mips(img, cap)
	var pw := _padded_side(w, block)
	var ph := _padded_side(h, block)
	if pw == w and ph == h:
		return
	var out := Image.create_empty(pw, ph, false, img.get_format())
	out.blit_rect(img, Rect2i(0, 0, w, h), Vector2i.ZERO)
	for x in range(w, pw):
		out.blit_rect(img, Rect2i(w - 1, 0, 1, h), Vector2i(x, 0))
	var last := out.get_region(Rect2i(0, h - 1, pw, 1))
	for y in range(h, ph):
		out.blit_rect(last, Rect2i(0, 0, pw, 1), Vector2i(0, y))
	img.copy_from(out)


static func _padded_side(side: int, block: int) -> int:
	if side <= block / 2:   # retained side of one or two texels
		block = 4
	return side if side < 3 else (side + block - 1) / block * block


static func _skip_mips(img: Image, cap: int) -> int:
	var level := 0
	while cap > 0 and maxi(img.get_width(), img.get_height()) > (cap << level):
		level += 1
	return level


# srgb: a colour or emissive map. false is plain data (AO, roughness, metal, masks). paired_normal: the uncompressed normal
# map of the same material, given for a roughness or ORM map only.
func _compress(img: Image, normal := false, srgb := true, paired_normal: Image = null, cap := 0) -> Texture2D:
	_canonical(img, cap)
	var first := _skip_mips(img, cap)
	if normal:
		img.generate_mipmaps(first > 0)   # normalize averaged normals when they become the new base
	elif srgb:
		img = linear_light_mips(img)
	elif paired_normal != null:
		img = toksvig_mips(img, paired_normal)
	else:
		img.generate_mipmaps()
	# Keep the existing chain verbatim. In particular, mip 1 already includes the
	# full normal's variance, and emission has been averaged in linear light.
	if first > 0:
		img = Image.create_from_data(maxi(1, img.get_width() >> first), maxi(1, img.get_height() >> first),
			true, img.get_format(), img.get_data().slice(img.get_mipmap_offset(first)))
	# the ship texture rule (godot/assets/ships/README.md, A4): BC7 high quality for colour, ORM and emissive; BC5 for
	# normal maps (RGTC from the normal source); mipmaps on; nothing HDR. Falls back to S3TC where BC7 is unavailable.
	if normal:
		# Issue 1777 (engine audit item): this already writes true BC5. Godot 4.7 has no Image.COMPRESS_RGTC; S3TC with the
		# normal source compresses the two normal channels as RGTC_RG (BC5, 8 bits each), measured in
		# render/test/ship_look_v2_check.gd, which fails if that ever changes.
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
	else:
		# Issue 5018: use sRGB perceptual/channel handling for colour/emissive maps; keep linear data maps generic.
		var src := Image.COMPRESS_SOURCE_SRGB if srgb else Image.COMPRESS_SOURCE_GENERIC
		if img.compress(Image.COMPRESS_BPTC, src) != OK:
			img.compress(Image.COMPRESS_S3TC, src)
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- mip levels (issue 4372)

# Image.generate_mipmaps() averages the stored bytes. For sRGB colour that is too dark: a black and white checker lands on
# 128 where the light it stands for is 188. Image.srgb_to_linear() is no way round it, since it rounds to 8 bits and
# crushes the darks, so the averaging runs here on 18 bits of linear light. One int carries a texel, a 20 bit field per
# channel, so four texels add in one go; two tables replace every pow().
const LIN_MAX := 262143          # white in one channel's 18 bits
const LIN_ROUND := 2 | (2 << 20) | (2 << 40)
const MIP_BANDS := 32            # worker slices per mip level
const MIP_SERIAL_TEXELS := 16384   # a smaller level is quicker on this thread
static var _lin_rg := PackedInt64Array()       # low two bytes of an RGBA8 texel -> its linear red and green fields
static var _lin_b := PackedInt64Array()        # blue byte -> its linear blue field
static var _lin_to_srgb := PackedByteArray()   # 18 bit linear -> sRGB byte
static var _srgb_tone := PackedInt64Array()    # sRGB byte -> 18 bit linear
static var _data_tone := PackedInt64Array()    # plain data or alpha byte -> the same 18 bits, undone by >> 10
static var _unit_normal := PackedVector3Array()   # low two bytes of a normal map texel -> the unit normal the GPU rebuilds


static func _mip_tables() -> void:
	if not _unit_normal.is_empty():
		return
	var lin := PackedInt64Array()
	for v in 256:
		var c := v / 255.0
		lin.append(roundi((c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)) * LIN_MAX))
		var top := LIN_MAX + 1
		if v < 255:
			var edge := (v + 0.5) / 255.0
			top = ceili((edge / 12.92 if edge <= 0.04045 else pow((edge + 0.055) / 1.055, 2.4)) * LIN_MAX)
		var run := PackedByteArray()
		run.resize(top - _lin_to_srgb.size())
		run.fill(v)
		_lin_to_srgb.append_array(run)
	_srgb_tone = lin
	for v in 256:
		_lin_b.append(lin[v] << 40)
		_data_tone.append(v << 10)
	_lin_rg.resize(65536)
	var units := PackedVector3Array()
	units.resize(65536)
	for g in 256:
		var y := g / 127.5 - 1.0
		for r in 256:
			var x := r / 127.5 - 1.0
			_lin_rg[r | (g << 8)] = lin[r] | (lin[g] << 20)
			# BC5 keeps x and y only; the shader rebuilds z, so the stored blue byte (and its rounding) never counts.
			units[r | (g << 8)] = Vector3(x, y, sqrt(maxf(0.0, 1.0 - x * x - y * y))).normalized()
	_unit_normal = units


# One mip level as RGBA8 texels in a PackedInt32Array, read out of an image that has its mip chain.
static func _level_texels(rgba: Image, level: int) -> PackedInt32Array:
	var data := rgba.get_data()
	var from := rgba.get_mipmap_offset(level)
	var to := rgba.get_mipmap_offset(level + 1) if level < rgba.get_mipmap_count() else data.size()
	return data.slice(from, to).to_int32_array()


# Runs band(out, i, y0, y1) over rows, on the worker pool when the texels to read are many, and returns out in row order.
static func _in_bands(rows: int, reads: int, band: Callable) -> Array:
	var n := 1 if reads < MIP_SERIAL_TEXELS else mini(rows, MIP_BANDS)
	var out := []
	out.resize(n)
	var one := func(i: int) -> void:
		band.call(out, i, rows * i / n, rows * (i + 1) / n)
	if n == 1:
		one.call(0)
	else:
		WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(one, n, -1, true, "ship map mips"))
	return out


# Two by two halving is the exact average only while a side is even (or already one). From the first odd side on it would drop
# the last row or column, as generate_mipmaps() does: each level is then averaged over its whole area, straight from level 0,
# because a level above that is itself an odd split has already mixed texels across the edges the next one needs.
static func _halves(w: int, h: int) -> bool:
	return (w == 1 or w % 2 == 0) and (h == 1 or h % 2 == 0)


# Which of n source texels each of the size texels along one side covers, and how much of each, in whole numbers: a texel's
# shares add up to n. Returns [from, cell, share]: texel t reads entries from[t] to from[t + 1] - 1 of the other two. A side
# with no more source texels than texels has nothing to average, so each takes the one under its middle.
static func _side_cover(n: int, size: int) -> Array:
	var from := PackedInt32Array()
	var cell := PackedInt32Array()
	var share := PackedInt32Array()
	for t in size:
		from.append(cell.size())
		if n <= size:
			cell.append((2 * t + 1) * n / (2 * size))
			share.append(n)
			continue
		for c in range(t * n / size, ((t + 1) * n + size - 1) / size):   # t * n / size to (t + 1) * n / size
			cell.append(c)
			share.append(mini((c + 1) * size, (t + 1) * n) - maxi(c * size, t * n))
	from.append(cell.size())
	return [from, cell, share]


# One level of an RGBA8 map averaged over the exact area of every texel, from level 0. Sums stay whole numbers, so nothing is
# rounded before the end. tone: _srgb_tone for colour (averaged as light), _data_tone for data. Alpha is always plain data.
static func _area_level(texels: PackedInt32Array, sw: int, sh: int, w: int, h: int, tone: PackedInt64Array) -> PackedByteArray:
	var rg := PackedInt64Array()
	var ba := PackedInt64Array()
	for part: Array in _in_bands(sh, sw * sh, _area_across.bind(texels, sw, _side_cover(sw, w), tone)):
		rg.append_array(part[0])
		ba.append_array(part[1])
	var bytes := PackedByteArray()
	for part: PackedInt32Array in _in_bands(h, w * sh, _area_down.bind(rg, ba, w, _side_cover(sh, h), sw * sh, tone == _srgb_tone)):
		bytes.append_array(part.to_byte_array())
	return bytes


# Every source row summed along x: two channels to an int, 32 bits each (18 bits of value, 14 of width).
static func _area_across(out: Array, i: int, y0: int, y1: int, texels: PackedInt32Array, sw: int, across: Array, tone: PackedInt64Array) -> void:
	var from: PackedInt32Array = across[0]
	var cell: PackedInt32Array = across[1]
	var share: PackedInt32Array = across[2]
	var data := _data_tone
	var rg := PackedInt64Array()
	var ba := PackedInt64Array()
	for y in range(y0, y1):
		var row := y * sw
		for x in from.size() - 1:
			var a := 0
			var b := 0
			for k in range(from[x], from[x + 1]):
				var p := texels[row + cell[k]]
				a += (tone[p & 0xFF] | (tone[(p >> 8) & 0xFF] << 32)) * share[k]
				b += (tone[(p >> 16) & 0xFF] | (data[(p >> 24) & 0xFF] << 32)) * share[k]
			rg.append(a)
			ba.append(b)
	out[i] = [rg, ba]


# Those rows summed along y, divided by the whole area and written back as RGBA8 texels.
static func _area_down(out: Array, i: int, y0: int, y1: int, rg: PackedInt64Array, ba: PackedInt64Array, w: int, along: Array, area: int, srgb: bool) -> void:
	var from: PackedInt32Array = along[0]
	var cell: PackedInt32Array = along[1]
	var share: PackedInt32Array = along[2]
	var enc := _lin_to_srgb
	var half := area / 2
	var texels := PackedInt32Array()
	for y in range(y0, y1):
		for x in w:
			var r := half
			var g := half
			var b := half
			var a := half
			for k in range(from[y], from[y + 1]):
				var at := cell[k] * w + x
				var n := share[k]
				r += (rg[at] & 0xFFFFFFFF) * n
				g += ((rg[at] >> 32) & 0xFFFFFFFF) * n
				b += (ba[at] & 0xFFFFFFFF) * n
				a += ((ba[at] >> 32) & 0xFFFFFFFF) * n
			r /= area
			g /= area
			b /= area
			if srgb:
				texels.append(enc[r] | (enc[g] << 8) | (enc[b] << 16) | (((a / area + 512) >> 10) << 24))
			else:
				texels.append(((r + 512) >> 10) | (((g + 512) >> 10) << 8) | (((b + 512) >> 10) << 16) | (((a / area + 512) >> 10) << 24))
	out[i] = texels


# Colour while both sides halve. src is the level above: RGBA8 texels for level 1, packed linear texels after that. alpha is
# the engine's own (linear) level, for its alpha byte.
static func _colour_band(out: Array, i: int, y0: int, y1: int, src: Variant, sw: int, sh: int, w: int, alpha: PackedInt32Array) -> void:
	var texels := PackedInt32Array()
	var linear := PackedInt64Array()
	texels.resize((y1 - y0) * w)
	linear.resize((y1 - y0) * w)
	var right := 1 if sw > 1 else 0
	var down := sw if sh > 1 else 0
	var first: PackedInt32Array = src if src is PackedInt32Array else PackedInt32Array()
	var upper: PackedInt64Array = src if src is PackedInt64Array else PackedInt64Array()
	var from_bytes := not first.is_empty()
	var rg := _lin_rg
	var bl := _lin_b
	var enc := _lin_to_srgb
	var k := 0
	for y in range(y0, y1):
		var a := y * 2 * sw
		var at := y * w
		for x in w:
			var sum := LIN_ROUND
			if from_bytes:
				var p := first[a]
				var q := first[a + right]
				var r := first[a + down]
				var s := first[a + down + right]
				sum += rg[p & 0xFFFF] + bl[(p >> 16) & 0xFF] + rg[q & 0xFFFF] + bl[(q >> 16) & 0xFF] \
					+ rg[r & 0xFFFF] + bl[(r >> 16) & 0xFF] + rg[s & 0xFFFF] + bl[(s >> 16) & 0xFF]
			else:
				sum += upper[a] + upper[a + right] + upper[a + down] + upper[a + down + right]
			var cr := (sum >> 2) & LIN_MAX
			var cg := (sum >> 22) & LIN_MAX
			var cb := (sum >> 42) & LIN_MAX
			linear[k] = cr | (cg << 20) | (cb << 40)
			texels[k] = enc[cr] | (enc[cg] << 8) | (enc[cb] << 16) | (alpha[at] & 0xFF000000)
			k += 1
			at += 1
			a += 2
	out[i] = [texels, linear]


# An sRGB colour map with its whole mip chain averaged as light. Level 0 keeps the source bytes; alpha stays linear.
static func linear_light_mips(img: Image) -> Image:
	_mip_tables()
	var rgba := img.duplicate() as Image
	rgba.convert(Image.FORMAT_RGBA8)
	rgba.generate_mipmaps()
	var levels := rgba.get_mipmap_count()
	if levels == 0:   # one texel
		rgba.convert(img.get_format())
		return rgba
	var bytes := rgba.get_data().slice(0, rgba.get_mipmap_offset(1))
	var sw := img.get_width()
	var sh := img.get_height()
	var source := _level_texels(rgba, 0)
	var src: Variant = source
	var halving := true
	for level in range(1, levels + 1):
		var w := maxi(1, sw >> 1)
		var h := maxi(1, sh >> 1)
		halving = halving and _halves(sw, sh)
		if not halving:
			bytes.append_array(_area_level(source, img.get_width(), img.get_height(), w, h, _srgb_tone))
			sw = w
			sh = h
			continue
		var linear := PackedInt64Array()
		for part: Array in _in_bands(h, w * h, _colour_band.bind(src, sw, sh, w, _level_texels(rgba, level))):
			bytes.append_array((part[0] as PackedInt32Array).to_byte_array())
			linear.append_array(part[1])
		src = linear
		sw = w
		sh = h
	var out := Image.create_from_data(img.get_width(), img.get_height(), true, Image.FORMAT_RGBA8, bytes)
	out.convert(img.get_format())
	return out


# A normal map's next level down as plain averages of the unit normals. Where they disagree the average is short, and that
# length is all Toksvig needs. Each side halves on its own (half_x, half_y); with neither it only unpacks the texels.
# src: RGBA8 texels first, averages after that.
static func _normal_band(out: Array, i: int, y0: int, y1: int, src: Variant, sw: int, w: int, half_x: bool, half_y: bool) -> void:
	var avg := PackedVector3Array()
	avg.resize((y1 - y0) * w)
	var right := 1 if half_x else 0
	var step := 2 if half_x else 1
	var down := sw if half_y else 0
	var first: PackedInt32Array = src if src is PackedInt32Array else PackedInt32Array()
	var upper: PackedVector3Array = src if src is PackedVector3Array else PackedVector3Array()
	var from_bytes := not first.is_empty()
	var unit := _unit_normal
	var k := 0
	for y in range(y0, y1):
		var a := y * (sw + down)
		for x in w:
			if from_bytes:
				avg[k] = (unit[first[a] & 0xFFFF] + unit[first[a + right] & 0xFFFF]
					+ unit[first[a + down] & 0xFFFF] + unit[first[a + down + right] & 0xFFFF]) * 0.25
			else:
				avg[k] = (upper[a] + upper[a + right] + upper[a + down] + upper[a + down + right]) * 0.25
			k += 1
			a += step
	out[i] = avg


# Unit normals laid onto a roughness level of w x h by the exact area each texel covers. The sums run in 64 bits (a long row
# of 32 bit ones would come out short by itself, and short is what counts as relief).
static func _fit_normals(normals: PackedVector3Array, nw: int, nh: int, w: int, h: int) -> PackedVector3Array:
	var rows := _join_normals(_in_bands(nh, nw * nh, _fit_band.bind(normals, nw, _side_cover(nw, w), true)))
	return _join_normals(_in_bands(h, w * nh, _fit_band.bind(rows, w, _side_cover(nh, h), false)))


# One side of that: along x (every source row to w texels) or along y (those rows to h).
static func _fit_band(out: Array, i: int, y0: int, y1: int, src: PackedVector3Array, stride: int, cover: Array, across: bool) -> void:
	var from: PackedInt32Array = cover[0]
	var cell: PackedInt32Array = cover[1]
	var share: PackedInt32Array = cover[2]
	var step := 1 if across else stride
	var fitted := PackedVector3Array()
	for y in range(y0, y1):
		for x in (from.size() - 1 if across else stride):
			var t := x if across else y
			var base := y * stride if across else x
			var sx := 0.0
			var sy := 0.0
			var sz := 0.0
			var n := 0
			for k in range(from[t], from[t + 1]):
				var v := src[base + cell[k] * step]
				sx += v.x * share[k]
				sy += v.y * share[k]
				sz += v.z * share[k]
				n += share[k]
			fitted.append(Vector3(sx / n, sy / n, sz / n))
	out[i] = fitted


static func _join_normals(parts: Array) -> PackedVector3Array:
	var all := PackedVector3Array()
	for part: PackedVector3Array in parts:
		all.append_array(part)
	return all


# Toksvig's transfer for one texel: the roughness (0 to 1) that spreads a highlight as wide as the averaged normals did.
# The same r * r + variance form as Godot's own importer (Image.generate_mipmap_roughness, which scripts cannot call).
static func toksvig_roughness(rough: float, normal_len: float) -> float:
	return sqrt(clampf(rough * rough + clampf((1.0 - normal_len) / maxf(normal_len, 1e-4), 0.0, 1.0), 0.0, 1.0))


static func _rough_band(out: Array, i: int, y0: int, y1: int, texels: PackedInt32Array, w: int, avg: PackedVector3Array) -> void:
	var mine := texels.slice(y0 * w, y1 * w)
	var at := y0 * w
	for k in mine.size():
		var length := avg[at + k].length()
		if length < 0.99999:
			var p := mine[k]
			var g := (p >> 8) & 0xFF
			mine[k] = (p & ~0xFF00) | (maxi(g, roundi(toksvig_roughness(g / 255.0, length) * 255.0)) << 8)
	out[i] = mine


# A roughness or ORM map (roughness in green) with plain linear mips, plus the roughness its normal map's relief turns into
# as it averages away. Level 0 keeps the source bytes and no level gets smoother. The two maps share one UV set, so each
# texel takes the normals its own patch of the hull covers, whatever the two shapes and however they divide. A normal map
# no bigger than a level has lost nothing there and changes nothing.
static func toksvig_mips(img: Image, normal: Image) -> Image:
	_mip_tables()
	var rgba := img.duplicate() as Image
	rgba.convert(Image.FORMAT_RGBA8)
	rgba.generate_mipmaps()
	var levels := rgba.get_mipmap_count()
	if levels == 0:   # one texel
		rgba.convert(img.get_format())
		return rgba
	var relief := normal.duplicate() as Image
	_canonical(relief)
	relief.convert(Image.FORMAT_RGBA8)
	var normal_w := relief.get_width()
	var normal_h := relief.get_height()
	var normal_texels := relief.get_data().to_int32_array()
	var units := PackedVector3Array()   # those as unit normals, made when a level first needs them
	var avg: Variant = normal_texels    # the normals halved as far as they go, nw x nh
	var nw := normal_w
	var nh := normal_h
	var source := _level_texels(rgba, 0)
	var bytes := source.to_byte_array()
	var w := img.get_width()
	var h := img.get_height()
	var halving := true
	for level in range(1, levels + 1):
		halving = halving and _halves(w, h)
		w = maxi(1, w >> 1)
		h = maxi(1, h >> 1)
		var texels := _level_texels(rgba, level) if halving else _area_level(source, img.get_width(), img.get_height(), w, h, _data_tone).to_int32_array()
		if normal_w <= w and normal_h <= h:
			bytes.append_array(texels.to_byte_array())   # no relief lost yet
			continue
		# Halving is exact while the two grids line up, and quick: that is every map of a matching shape.
		while (nw > w and nw % (2 * w) == 0) or (nh > h and nh % (2 * h) == 0):
			var half_x := nw > w and nw % (2 * w) == 0
			var half_y := nh > h and nh % (2 * h) == 0
			var next_w := nw >> 1 if half_x else nw
			var next_h := nh >> 1 if half_y else nh
			avg = _join_normals(_in_bands(next_h, next_w * next_h, _normal_band.bind(avg, nw, next_w, half_x, half_y)))
			nw = next_w
			nh = next_h
		var normals: PackedVector3Array
		if nw > w or nh > h:   # any other ratio: each texel's own area of the whole map
			if units.is_empty():
				units = _join_normals(_in_bands(normal_h, normal_w * normal_h, _normal_band.bind(normal_texels, normal_w, normal_w, false, false)))
			normals = _fit_normals(units, normal_w, normal_h, w, h)
		elif nw < w or nh < h:   # a side with fewer normals than texels: spread them for this level only
			normals = _fit_normals(avg, nw, nh, w, h)
		else:
			normals = avg
		for part: PackedInt32Array in _in_bands(h, w * h, _rough_band.bind(texels, w, normals)):
			bytes.append_array(part.to_byte_array())
	var out := Image.create_from_data(img.get_width(), img.get_height(), true, Image.FORMAT_RGBA8, bytes)
	out.convert(img.get_format())
	return out


# ---------------------------------------------------------------- the game's hull format (ships3d.js decodeAIHull)

func _decode(j: Dictionary) -> Dictionary:
	var ext: Array = j["ext"]
	var p := Marshalls.base64_to_raw(j["p"])
	var q := Marshalls.base64_to_raw(j["q"])
	var ib := Marshalls.base64_to_raw(j["i"])
	var n := p.size() / 6
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	pos.resize(n)
	nor.resize(n)
	var ex := float(ext[0]) / 32767.0
	var ey := float(ext[1]) / 32767.0
	var ez := float(ext[2]) / 32767.0
	for v in n:
		pos[v] = Vector3(p.decode_s16(v * 6) * ex, p.decode_s16(v * 6 + 2) * ey, p.decode_s16(v * 6 + 4) * ez)
		nor[v] = Vector3(q.decode_s8(v * 3), q.decode_s8(v * 3 + 1), q.decode_s8(v * 3 + 2)).normalized()
	var idx := PackedInt32Array()
	if bool(j.get("i32", false)):
		idx = ib.to_int32_array()
	else:
		idx.resize(ib.size() / 2)
		for k in idx.size():
			idx[k] = ib.decode_u16(k * 2)
	# Godot's winding is the reverse of glTF's and Babylon's: swap two corners of every triangle
	for k in range(0, idx.size() - 2, 3):
		var t := idx[k + 1]
		idx[k + 1] = idx[k + 2]
		idx[k + 2] = t
	var out := {"pos": pos, "nor": nor, "idx": idx}
	if j.has("u"):
		var u := Marshalls.base64_to_raw(j["u"])
		var uv := PackedVector2Array()
		uv.resize(n)
		for v in n:
			uv[v] = Vector2(u.decode_u16(v * 4) / 65535.0, 1.0 - u.decode_u16(v * 4 + 2) / 65535.0)
		out["uv"] = uv
	if j.has("a"):
		var a := Marshalls.base64_to_raw(j["a"])
		var col := PackedColorArray()
		col.resize(n)
		for v in n:
			var k := a[v] / 255.0
			col[v] = Color(k, k, k, 1.0)
		out["col"] = col
	return out


func _mesh(d: Dictionary, mat: Material) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = d["pos"]
	arr[Mesh.ARRAY_NORMAL] = d["nor"]
	if d.has("uv"):
		arr[Mesh.ARRAY_TEX_UV] = d["uv"]
	if d.has("col"):
		arr[Mesh.ARRAY_COLOR] = d["col"]
	arr[Mesh.ARRAY_INDEX] = d["idx"]
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if d.has("uv"):
		# tangents for the normal map
		var st := SurfaceTool.new()
		st.create_from(am, 0)
		st.generate_tangents()
		am = st.commit()
	am.surface_set_material(0, mat)
	return am


func _fac_of(code: String) -> String:
	for k in HT.AI_HULLS:
		if HT.AI_HULLS[k] == code:
			var f: String = k.split("|")[0]
			return f
	return "meridian"


func _build_hull(code: String) -> void:
	var out := gen_root.path_join("hulls/%s.res" % code)
	var fac := _fac_of(code)
	var fin := HT.finish(fac)
	if _current(manifest["hulls"], code, out, HT.finish_key(fin)):
		return
	var jp := _find(code + ".json")
	if jp == "":
		push_warning("hull missing: " + code)
		return
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var d := _decode(j)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(fin[0])
	m.metallic = fin[1]
	m.roughness = fin[2]
	m.vertex_color_use_as_albedo = d.has("col")  # the baked cavity and occlusion, per vertex
	var dir := jp.get_base_dir()
	if d.has("uv"):
		var nt := _tex(dir.path_join(code + "_n.webp"), true, false)
		if nt != null:
			m.normal_enabled = true
			m.normal_texture = nt
		var mt := _tex(dir.path_join(code + "_m.webp"), false, false)
		if mt != null:
			m.ao_enabled = true
			m.ao_texture = mt
			m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			m.ao_light_affect = 0.9
	var mesh := _mesh(d, m)
	ResourceSaver.save(mesh, out, ResourceSaver.FLAG_COMPRESS)
	var aabb := mesh.get_aabb()
	manifest["hulls"][code] = {"v": GEN_VERSION, "res": out, "fac": FactionIds.stem(fac), "finish": HT.finish_key(fin), "tris": idx_tris(d), "aabb": [aabb.position.x, aabb.position.y, aabb.position.z, aabb.size.x, aabb.size.y, aabb.size.z]}
	print("[assets] hull %s (%s) %d tris" % [code, jp.get_base_dir().get_file(), idx_tris(d)])


func idx_tris(d: Dictionary) -> int:
	return (d["idx"] as PackedInt32Array).size() / 3


# ---------------------------------------------------------------- the 8K flagships

func _build_hi(code: String) -> void:
	var out := gen_root.path_join("hi/%s.scn" % code)
	if prune_hi and FileAccess.file_exists(ships_base.path_join(code).path_join(code + ".glb")):
		print("[assets] max-detail %s skipped: the A4 ship %s replaces it" % [code, code])
		return
	if _current(manifest["hi"], code, out):
		return
	var files: Array = HT.HI_FILES[code]
	var root := Node3D.new()
	root.name = code
	for fname in files:
		var path := hi_dir.path_join(fname)
		if not FileAccess.file_exists(path):
			root.free()
			return
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
		if doc.append_from_file(path, st) != OK:
			push_warning("glTF not loaded: " + path)
			root.free()
			return
		var jm: Array = st.json.get("materials", [])
		var mats := st.get_materials()
		var compressed := {}
		for mi in mini(jm.size(), mats.size()):
			var bm := mats[mi] as BaseMaterial3D
			if bm == null:
				continue
			if (jm[mi] as Dictionary).has("emissiveTexture") and not ((jm[mi] as Dictionary).get("extensions", {}) as Dictionary).has("KHR_materials_emissive_strength"):
				bm.emission_energy_multiplier = 4.0   # as the A2 max mode: windows and running lights reach bloom
			_compress_material(bm, compressed, null, false)   # legacy gen/hi flagships keep their 8K maps
		var scene := doc.generate_scene(st)
		root.add_child(scene)
	_own(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	ResourceSaver.save(ps, out, ResourceSaver.FLAG_COMPRESS)
	root.free()
	manifest["hi"][code] = {"v": GEN_VERSION, "res": out}
	print("[assets] max-detail %s" % code)


# ---------------------------------------------------------------- A4 kit ships (godot/assets/ships/<CODE>/)

# A4's ships: the ship scene with every child kept by name (skin_<n> and skin_<n>_heavy hull patches that a breach hole
# replaces, hp_* hard points with their metadata), plus the breach parts (<CODE>_damage.glb, for G4) and the wreck chunks.
# True chirality (+Z starboard), so the battle does not mirror these. fx/API.md section 14; godot/assets/ships/README.md.
func _build_a4_ships() -> void:
	if not manifest.has("ships"):
		manifest["ships"] = {}
	_load_ship_specs()
	for d in ["ships", "damage", "wreck", "shields"] + (["tex"] if shared_tex else []):
		var dir_path := gen_root.path_join(d)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
		recover_backups_in_dir(dir_path)
	var base := ships_base
	var da := DirAccess.open(base)
	if da == null:
		if ships_only or not manifest["ships"].is_empty() or _micro_required():
			import_failures.append("ships_folder")   # nothing was checked, so nothing may be called finished
			manifest.erase("next_ship")   # and any hull may differ once the folder is back: start over then
			manifest.erase("next_ship_mip")
		return
	var codes := da.get_directories()
	codes.sort()
	# A cursor saved before a mip, cap or LOD change would skip stale ships.
	var resume := max_s > 0.0 and int(manifest.get("next_ship_mip", 0)) == TEX_MIP_VER
	resume = resume and int(manifest.get("ship_lod_v", 0)) == SHIP_LOD_VER
	resume = resume and int(manifest.get("ship_tex_v", -1)) == ship_tex_ver
	manifest["ship_lod_v"] = SHIP_LOD_VER
	manifest["ship_tex_v"] = ship_tex_ver
	var start := codes.bsearch(str(manifest.get("next_ship", ""))) if resume else 0
	var examined := false
	_stamps.clear()
	for i in range(start, codes.size()):
		var code := codes[i]
		var src := base.path_join(code).path_join(code + ".glb")
		if not FileAccess.file_exists(src):
			continue
		var out := gen_root.path_join("ships/%s.scn" % code)
		# A ships-only slice examines at least one hull. A full build shares its deadline with the earlier stages.
		# Once admitted, finish the ship even if hashing it uses the remaining time.
		if (examined or not ships_only) and max_s > 0.0 and (Time.get_ticks_msec() - t_start) / 1000.0 > max_s:
			manifest["next_ship"] = code
			manifest["next_ship_mip"] = TEX_MIP_VER
			out_of_time = true
			# Defer _check_a4_ships() until a later slice resumes at next_ship and finishes the build.
			return
		examined = true
		var stamp := source_stamp(base, code)
		_stamps[code] = stamp
		var spec := _ship_bake_spec(code)
		if _ship_current(code, stamp) and not force:
			_upgrade_ship_v4_in_place(code, out, stamp, spec, manifest["ships"][code])
			continue
		var e := {"v": GEN_VERSION, "res": out, "mirror": false, "src": stamp, "tex_pool": 1 if shared_tex else 0, "tex_mip": TEX_MIP_VER, "albedo_mean_v": ALBEDO_MEAN_VER}
		e["lod_v"] = SHIP_LOD_VER
		e["tex_v"] = ship_tex_ver
		var used: Variant = {} if shared_tex else null   # the pool files this hull's three scenes name
		var shield_out := gen_root.path_join("shields/%s.res" % code) if bool(spec.get("bake_shield", false)) else ""
		var bake_out := {"look_ok": false, "shield_ok": false}
		if not _glb_to_scene(src, out, code, used, spec, shield_out, stamp, bake_out):
			import_failures.append(code)
		else:
			if bool(bake_out["look_ok"]):
				e["look_bake"] = _expected_look_sig(spec, detail_dir)
			if not shield_out.is_empty():
				var expected_tag := SHIELD_CACHE.prebake_tag(CAGE.shape_tag(true))
				if bool(bake_out["shield_ok"]):
					e["shield"] = shield_out
					e["shield_tag"] = expected_tag
				else:
					push_warning("[assets] shield cage bake skipped for %s (runtime fallback will be used)" % code)
					e["shield_tag"] = expected_tag
					e["shield_skipped"] = true
			for extra in [["_damage", gen_root.path_join("damage/%s_damage.scn")], ["_wreck", gen_root.path_join("wreck/%s_wreck.scn")]]:
				var sp := base.path_join(code).path_join(code + extra[0] + ".glb")
				if not FileAccess.file_exists(sp):
					continue
				if _glb_to_scene(sp, extra[1] % code, code + extra[0], used):
					e[extra[0].substr(1)] = extra[1] % code
				else:
					import_failures.append(code + extra[0])
					e["v"] = 0   # Retry this hull even if the source stamp is unchanged.
			if used is Dictionary:
				var names: Array = (used as Dictionary).keys()
				names.sort()
				e["tex"] = names
			manifest["ships"][code] = e
			_save_manifest()
			print("[assets] A4 ship %s%s" % [code, " (+ breach parts)" if e.has("damage") else ""])
	manifest.erase("next_ship")
	manifest.erase("next_ship_mip")
	_hold_for_stale_ships()
	bake_micro_arrays()
	_upgrade_remaining_pool_tex()
	_prune_stale_parts()
	_prune_stale_shields()
	_prune_superseded_hi()
	_prune_stale_tex()
	_check_a4_ships()


# Issue 4372: the scan may only call itself finished when every installed ship has a current row and every row has its ship.
# One that does not (its import failed in an earlier slice, say) counts as a failure of this run, and the next run resumes at
# the first of them. Ships before the resume cursor get the scan's own checks here: their files may have changed since the
# slice that built them. A row whose source GLB is gone was never scanned, yet the game still draws it, so it holds too.
func _hold_for_stale_ships() -> void:
	var codes := _installed_ships()
	for code: String in manifest["ships"]:
		if not codes.has(code):
			codes.append(code)
			print("[assets] ship %s is in the cache but %s is missing: put it back, or drop the row with --ships-only --force (it rebuilds every ship)" % [code, _ship_glb(code)])
	codes.sort()
	for code: String in codes:
		if _ship_verified(code):
			continue
		if not manifest.has("next_ship"):
			manifest["next_ship"] = code
			manifest["next_ship_mip"] = TEX_MIP_VER
		if not import_failures.has(code):
			import_failures.append(code)


func _ship_glb(code: String) -> String:
	return ships_base.path_join(code).path_join(code + ".glb")


func _installed_ships() -> Array:
	if not DirAccess.dir_exists_absolute(ships_base):
		return []
	var codes := Array(DirAccess.get_directories_at(ships_base))
	codes.sort()
	return codes.filter(func(code: String) -> bool: return FileAccess.file_exists(_ship_glb(code)))


# Whether a ship's cached files are what its source folder would build now. A row that is not loses its version, so the next
# scan rebuilds it.
func _ship_current(code: String, stamp: String) -> bool:
	var out := gen_root.path_join("ships/%s.scn" % code)
	recover_backup(out)
	if not manifest["ships"].has(code):
		return false
	var me: Dictionary = manifest["ships"][code]
	# A4 re-exports ships under the same names. Check geometry and paint even when the generator version is current.
	var ok := FileAccess.file_exists(out) and str(me.get("src", "")) == stamp
	# A previously interrupted import can leave a current hull with a missing part.
	for part in ["damage", "wreck"]:
		var required := FileAccess.file_exists(ships_base.path_join(code).path_join(code + "_" + part + ".glb"))
		if required and (not me.has(part) or not FileAccess.file_exists(str(me[part]))):
			ok = false
	# Issue 4043: switching the pool on or off, or a lost pool file, rebuilds the hull.
	if int(me.get("tex_pool", 0)) != (1 if shared_tex else 0):
		ok = false
	elif shared_tex:
		for f in me.get("tex", []):
			var tp := gen_root.path_join("tex").path_join(str(f))
			recover_backup(tp)
			if not FileAccess.file_exists(tp):
				ok = false
	if not ok:
		me["v"] = 0
	return _row_current(code)


# The same for a ship this run's scan may not have reached. Its source is hashed only when its row looks current. Without a
# source nothing can be verified, but the row keeps its version: the same GLB put back needs no rebuild.
func _ship_verified(code: String) -> bool:
	if not _row_current(code) or not FileAccess.file_exists(_ship_glb(code)):
		return false
	if not _stamps.has(code):
		_stamps[code] = source_stamp(ships_base, code)
	return _ship_current(code, _stamps[code])


# The row alone: builder, mip generation, map caps and mesh LOD policy.
func _row_current(code: String) -> bool:
	var row: Dictionary = manifest["ships"].get(code, {})
	return int(row.get("v", 0)) == GEN_VERSION and int(row.get("tex_mip", 0)) == TEX_MIP_VER \
		and int(row.get("lod_v", 0)) == SHIP_LOD_VER and int(row.get("tex_v", -1)) == ship_tex_ver


func _load_ship_specs() -> void:
	_ship_specs.clear()
	var m = _read_json(ships_base.path_join("manifest.json"))
	if not (m is Dictionary) and ships_base == "res://assets/ships":
		m = _read_json("res://assets/ships/manifest.json")
	if m is Dictionary and m.get("ships") is Dictionary:
		_ship_specs = m["ships"]


func _ship_bake_spec(code: String) -> Dictionary:
	var row: Dictionary = _ship_specs.get(code, {}) if _ship_specs.get(code) is Dictionary else {}
	var fac := str(row.get("faction", ""))
	var cls := str(row.get("cls", ""))
	var wing_role := str(row.get("wing_role", ""))
	if fac.is_empty() and ships_base == "res://assets/ships":
		for k in HT.AI_HULLS:
			if HT.AI_HULLS[k] == code:
				var parts: PackedStringArray = String(k).split("|")
				if parts.size() == 2 and parts[0] != "craft" and parts[0] != "obj":
					fac = parts[0]
					cls = parts[1]
				break
	if fac.is_empty():
		return {"bake_look": false, "bake_shield": false, "fac": "", "cls": cls, "fit_detail": false}
	var cls_low := cls.to_lower()
	if code.begins_with("station_") or code == "O1_37" or code == "O3_11" or cls_low in ["station", "beacon"]:
		return {"bake_look": false, "bake_shield": false, "fac": fac, "cls": cls, "fit_detail": false}
	if cls == "Squadron":
		return {
			"bake_look": bake_look_v4 and not wing_role.is_empty(),
			"bake_shield": false,
			"fac": fac,
			"cls": cls,
			"fit_detail": false,
		}
	var has_shield: bool = FLOOK.of(fac).get("shield") is Color
	return {
		"bake_look": bake_look_v4,
		"bake_shield": bake_shields_v4 and has_shield,
		"fac": fac,
		"cls": cls,
		"fit_detail": true,
	}


static func detail_files_sig(faction: String, dir := LOOK.DETAIL_DIR) -> String:
	var stem := FactionIds.stem(faction)
	var detail_fac := str((LOOK.READ.get(stem, {}) as Dictionary).get("detail", stem))
	if not (detail_fac in LOOK.DETAIL_FACTIONS):
		return ""
	var sig: Array = []
	for suf: String in ["_grain.png", "_n.png"]:
		var p: String = dir.path_join(detail_fac + suf)
		if FileAccess.file_exists(p):
			sig.append([detail_fac + suf, FileAccess.get_size(p), FileAccess.get_sha256(p)])
		else:
			sig.append([detail_fac + suf, -1, ""])
	return JSON.stringify(sig, "", true).sha256_text().left(16)


static func _expected_look_sig(spec: Dictionary, dir := LOOK.DETAIL_DIR) -> String:
	var fac := str(spec.get("fac", ""))
	return "%d|%s|%s|%d|%s|%s" % [LOOK.LOOK_BAKE_VER, FactionIds.stem(fac),
		LOOK.look_config_hash(fac), 1 if bool(spec.get("fit_detail", false)) else 0,
		detail_files_sig(fac, dir), _plate_sig(spec)]


# The plate part of a hull's look signature: the method version and the faction's numbers, "-" where no plates are baked.
static func _plate_sig(spec: Dictionary) -> String:
	var id := FactionIds.canon(str(spec.get("fac", "")))
	if not PLATES.has(id) or not bool(spec.get("fit_detail", false)):
		return "-"
	var rule := [PLATES[id], PLATE_CREASE, PLATE_THIN_U, PLATE_MIRROR_TOL, SOOT_DRIVE_U, SOOT_GUN_U]
	return "p%d.%s" % [PLATE_BAKE_VER, JSON.stringify(rule, "", true).sha256_text().left(8)]


static func _rel_xf(node: Node3D, ancestor: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var p: Node = node
	while p != null and p != ancestor:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


static func _collect_ship_meshes(n: Node, out: Array) -> void:
	for c in n.get_children():
		if String(c.name).begins_with("fx_"):
			continue
		if c is MeshInstance3D:
			out.append(c)
		_collect_ship_meshes(c, out)


static func _canonical_fit_scale(scene: Node3D, code: String, fac: String, cls: String) -> float:
	var meshes: Array = []
	_collect_ship_meshes(scene, meshes)
	var box := AABB()
	var first := true
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var bb := _rel_xf(mi, scene) * mi.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	if FactionIds.canon(fac) == "glasswrights":
		for child in scene.find_children("*", "Node3D", true, false):
			var asset := child as Node3D
			var raw_ex: Variant = asset.get_meta("extras") if asset.has_meta("extras") else {}
			var extra: Dictionary = raw_ex if raw_ex is Dictionary else {}
			var fit = extra.get("weapon_fit_bounds", [])
			if fit is Array and (fit as Array).size() == 6:
				var low := Vector3(float(fit[0]), float(fit[1]), float(fit[2]))
				var high := Vector3(float(fit[3]), float(fit[4]), float(fit[5]))
				if low.is_finite() and high.is_finite() and (high - low).x > 0.0:
					box = _rel_xf(asset, scene) * AABB(low, high - low)
					break
	var length := HT.drawn(float(HT.CLS_LEN["Transport"])) if cls.to_lower() == "transport" else HT.drawn_length(code, cls)
	return length / maxf(box.size.x, 1e-3)


func _detail_override_for(faction: String, pool_mode: bool) -> Array:
	var stem := FactionIds.stem(faction)
	var detail_fac := str((LOOK.READ.get(stem, {}) as Dictionary).get("detail", stem))
	if not (detail_fac in LOOK.DETAIL_FACTIONS):
		return []
	var cache_key := "%s|%d" % [detail_fac, 1 if pool_mode else 0]
	if _detail_cache.has(cache_key):
		return _detail_cache[cache_key]
	var g_path := detail_dir.path_join(detail_fac + "_grain.png")
	var n_path := detail_dir.path_join(detail_fac + "_n.png")
	if not FileAccess.file_exists(g_path) or not FileAccess.file_exists(n_path):
		return []
	var g_img := Image.new()
	var n_img := Image.new()
	if g_img.load_png_from_buffer(FileAccess.get_file_as_bytes(g_path)) != OK \
			or n_img.load_png_from_buffer(FileAccess.get_file_as_bytes(n_path)) != OK:
		return []
	var g_tex: Texture2D = _pooled(g_img, false, true) if pool_mode else _compress(g_img, false, true)
	var n_tex: Texture2D = _pooled(n_img, true, false) if pool_mode else _compress(n_img, true, false)
	if g_tex == null or n_tex == null:
		return []
	var alpha := LOOK._alpha_of(g_tex)
	var g_file := g_tex.resource_path.get_file() if pool_mode else ""
	var n_file := n_tex.resource_path.get_file() if pool_mode else ""
	var res := [g_tex, n_tex, alpha, g_file, n_file]
	_detail_cache[cache_key] = res
	return res


func _bake_scene_v4_look(scene: Node3D, code: String, spec: Dictionary, used_tex: Variant) -> bool:
	var fac := str(spec.get("fac", ""))
	if fac.is_empty():
		return false
	var pool_mode := used_tex is Dictionary
	var detail_pack := _detail_override_for(fac, pool_mode)
	var stem := FactionIds.stem(fac)
	var detail_fac := str((LOOK.READ.get(stem, {}) as Dictionary).get("detail", stem))
	if detail_fac in LOOK.DETAIL_FACTIONS and detail_pack.is_empty():
		push_warning("[assets] V4 look bake skipped for %s: detail maps for %s unavailable" % [code, detail_fac])
		return false
	# Separate imported interior rooms and mark fx_open_bay_trim BEFORE baking LOOK.hull().
	HULL.separate_imported_rooms(scene)
	scene.set_meta("fx_rooms_separated", true)
	var fit_detail := bool(spec.get("fit_detail", false))
	var fit_k := _canonical_fit_scale(scene, code, fac, str(spec.get("cls", ""))) if fit_detail else -1.0
	var detail_override: Array = [detail_pack[0], detail_pack[1], detail_pack[2]] if not detail_pack.is_empty() else []
	var meshes: Array = []
	_collect_ship_meshes(scene, meshes)
	var seen_mats := {}
	var used_detail := false
	var pool := gen_root.path_join("tex") + "/"
	var lifted_cache := {}
	var replaced_pool_files := {}
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si) as BaseMaterial3D
			if mat == null:
				continue
			var mid := mat.get_instance_id()
			if not seen_mats.has(mid):
				seen_mats[mid] = true
				var prev_alb := mat.albedo_texture
				LOOK.bake_hull_material(mat, fac, fit_k, detail_override)
				if mat.albedo_texture != null and mat.albedo_texture.resource_path.is_empty():
					var lifted_tex := mat.albedo_texture
					var lifted_id := lifted_tex.get_instance_id()
					var built: Texture2D = lifted_cache.get(lifted_id, null)
					if built == null:
						var lifted_img := lifted_tex.get_image()
						if lifted_img != null and not lifted_img.is_empty():
							lifted_img = lifted_img.duplicate()   # LOOK keeps the texture this image belongs to
							built = _pooled(lifted_img, false, true) if pool_mode else _compress(lifted_img, false, true)
							if built == null:
								return false
							lifted_cache[lifted_id] = built
					if built != null:
						mat.albedo_texture = built
						if pool_mode:
							if not built.resource_path.begins_with(pool):
								return false
							(used_tex as Dictionary)[built.resource_path.get_file()] = true
						# Drop pre-lift albedo texture from look_raw so V4 scenes never pin duplicate 4K textures in VRAM.
						if mat.has_meta("look_raw"):
							var raw_meta: Variant = mat.get_meta("look_raw")
							if raw_meta is Dictionary:
								(raw_meta as Dictionary).erase("at")
						if pool_mode and prev_alb != null and prev_alb != built and prev_alb.resource_path.begins_with(pool):
							replaced_pool_files[prev_alb.resource_path.get_file()] = true
				if not detail_pack.is_empty() and mat.detail_enabled and mat.detail_albedo == detail_pack[0]:
					used_detail = true
	if pool_mode and not replaced_pool_files.is_empty():
		var still_used := {}
		for m in meshes:
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(si) as BaseMaterial3D
				if mat == null:
					continue
				for prop in ["albedo_texture", "normal_texture", "orm_texture", "roughness_texture",
						"metallic_texture", "emission_texture", "ao_texture", "detail_albedo", "detail_normal"]:
					var t = mat.get(prop)
					if t is Texture2D and (t as Texture2D).resource_path.begins_with(pool):
						still_used[(t as Texture2D).resource_path.get_file()] = true
		for old_f in replaced_pool_files:
			if not still_used.has(old_f):
				(used_tex as Dictionary).erase(old_f)
	if used_detail and pool_mode and not str(detail_pack[3]).is_empty() and not str(detail_pack[4]).is_empty():
		(used_tex as Dictionary)[str(detail_pack[3])] = true
		(used_tex as Dictionary)[str(detail_pack[4])] = true
	if fit_detail:
		bake_plates(scene, stem, absf(fit_k))
	scene.set_meta("look_baked_ver", LOOK.LOOK_BAKE_VER)
	scene.set_meta("look_baked_fac", stem)
	scene.set_meta("look_baked_hash", LOOK.look_config_hash(fac))
	scene.set_meta("look_baked_k", absf(fit_k) if fit_k > 0.0 else 1.0)
	return true


# ---------------------------------------------------------------- plate tone and soot (issue 4169, issue 3065 Layer 1)

# The glTF names a ship's outer plating <CODE>_hull and <CODE>_parts. Joints, glow, glass, lamps and rooms have names of
# their own and are never touched.
static func _plate_material(mat: Material) -> bool:
	var m := mat as BaseMaterial3D
	if m == null or m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	if m.has_meta("fx_open_bay_trim") and bool(m.get_meta("fx_open_bay_trim")):
		return false
	var nm := m.resource_name.get_slice(".", 0)
	return (nm.ends_with("_hull") or nm.ends_with("_parts")) and not nm.begins_with("p3_")


# Joins two entries of a union-find list (GDScript hands packed arrays over by reference). The lower number always leads.
static func _join(up: PackedInt32Array, a: int, b: int) -> void:
	var ra := a
	while up[ra] != ra:
		ra = up[ra]
	var rb := b
	while up[rb] != rb:
		rb = up[rb]
	var lead := mini(ra, rb)
	up[ra] = lead
	up[rb] = lead
	up[a] = lead
	up[b] = lead


# One surface split into its real plates: "plate" names each vertex's region (faces joined across folds flatter than
# PLATE_CREASE, UV seams included), "body" the welded solid it belongs to. Nothing is cut or painted where the hull has no edge.
static func _surface_plates(arrays: Array) -> Dictionary:
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var nor: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var n := pos.size()
	if idx.is_empty():
		idx = PackedInt32Array(range(n))
	var plate := PackedInt32Array(range(n))
	var body := PackedInt32Array(range(n))
	var first := {}   # position -> the first vertex there
	var chain := PackedInt32Array()   # vertex -> the next vertex at the same place with a different face direction
	chain.resize(n)
	chain.fill(-1)
	for v in n:
		var p := pos[v]
		if not first.has(p):
			first[p] = v
			continue
		var at: int = first[p]
		body[v] = at   # v is its own root here (only earlier vertices were joined), so this is a union
		while true:
			if nor.is_empty() or nor[v].dot(nor[at]) > PLATE_CREASE:
				plate[v] = at
				break
			if chain[at] < 0:
				chain[at] = v
				break
			at = chain[at]
	for t in range(0, idx.size() - 2, 3):
		_join(plate, idx[t], idx[t + 1])
		_join(plate, idx[t + 1], idx[t + 2])
		_join(body, idx[t], idx[t + 1])
		_join(body, idx[t + 1], idx[t + 2])
	for v in n:   # a parent never has a higher number, so one pass flattens both
		plate[v] = plate[plate[v]]
		body[v] = body[body[v]]
	return {"plate": plate, "body": body, "idx": idx}


# Tone every outer plate and soot the plating round the drives and muzzles, in COLOR_0 (linear, multiplies the paint).
# Deterministic: a plate's tone comes from where it sits on the ship and how big it is, and a plate with a mirror twin across
# the keel (z = 0) takes the port one's (R256). A surface whose own COLOR_0 varies (the 24 authored joint primitives, any
# other authored colour) is left alone. Only its colour counts: the alpha byte names each vertex's micro-material slot
# (issue 4396), so it may vary on ordinary plating and goes through the bake untouched. k is game units per model unit.
# Returns counts for the checks.
static func bake_plates(scene: Node3D, faction: String, k: float) -> Dictionary:
	var stat := {"surfaces": 0, "authored": 0, "plates": 0, "pairs": 0, "sooted": 0}
	var id := FactionIds.canon(faction)
	if not PLATES.has(id) or k <= 0.0:
		return stat
	var rule: Dictionary = PLATES[id]
	var meshes: Array = []
	_collect_ship_meshes(scene, meshes)
	var jobs: Array = []
	var rows: Array = []   # one per plate: {c: centre, area, width, body: key of its solid, tone, twin}
	var seen := {}
	var length := 0.0
	for m in meshes:
		var mi := m as MeshInstance3D
		var mesh := mi.mesh as ArrayMesh
		if mesh == null or seen.has(mesh):
			continue
		seen[mesh] = true
		var xf := _rel_xf(mi, scene)
		length = maxf(length, (xf * mesh.get_aabb()).size.x)
		var ours: Dictionary = mesh.get_meta("plate_base") if mesh.has_meta("plate_base") else {}
		for si in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES or not _plate_material(mi.get_active_material(si)):
				continue
			var arrays := mesh.surface_get_arrays(si)
			var base := Color.WHITE
			var had := PackedColorArray()
			if arrays[Mesh.ARRAY_COLOR] is PackedColorArray:
				had = arrays[Mesh.ARRAY_COLOR]
			if ours.has(si):
				base = ours[si]
			elif not had.is_empty():
				base = had[0]
				if not _one_colour(had):
					stat["authored"] += 1
					continue
			# Godot's glTF import turns this flag on for only some of a ship's surfaces. It is the same switch the fittings
			# already draw with, on Godot's own material: no shader of ours, nothing for the shader bank.
			(mi.get_active_material(si) as BaseMaterial3D).vertex_color_use_as_albedo = true
			jobs.append({"mesh": mesh, "si": si, "xf": xf, "pos": arrays[Mesh.ARRAY_VERTEX], "base": base, "had": had,
				"split": _surface_plates(arrays), "row_of": {}})
	for job in jobs:
		_measure_plates(job, k, rows)
	stat["plates"] = rows.size()
	stat["pairs"] = _tone_plates(rows, float(rule["span"]), maxf(length, 1e-3))
	var soot := _soot_cells(scene, k, float(rule["drive"]), float(rule["gun"]))
	var by_mesh := {}
	for job in jobs:
		if not by_mesh.has(job["mesh"]):
			by_mesh[job["mesh"]] = []
		(by_mesh[job["mesh"]] as Array).append(job)
	for mesh: ArrayMesh in by_mesh:
		var surfaces: Array = mesh.get("_surfaces")
		var ours: Dictionary = (mesh.get_meta("plate_base") as Dictionary).duplicate() if mesh.has_meta("plate_base") else {}
		for job in by_mesh[mesh]:
			var rgba := _plate_colours(job, rows, soot, k, stat)
			surfaces[job["si"]] = _with_colour(surfaces[job["si"]], rgba)
			ours[job["si"]] = job["base"]
			stat["surfaces"] += 1
		mesh.set("_surfaces", surfaces)   # the raw surface: levels of detail, compression, names and materials stay as they are
		mesh.set_meta("plate_base", ours)
	return stat


# True when every vertex has one colour, whatever their alphas say.
static func _one_colour(colours: PackedColorArray) -> bool:
	var first := colours[0]
	if colours.count(first) == colours.size():
		return true
	for c in colours:
		if c.r != first.r or c.g != first.g or c.b != first.b:
			return false
	return true


# Adds each plate of a surface to rows, measured in ship space.
static func _measure_plates(job: Dictionary, k: float, rows: Array) -> void:
	var pos: PackedVector3Array = job["pos"]
	var xf: Transform3D = job["xf"]
	var plate: PackedInt32Array = job["split"]["plate"]
	var body: PackedInt32Array = job["split"]["body"]
	var idx: PackedInt32Array = job["split"]["idx"]
	var row_of: Dictionary = job["row_of"]
	var start := rows.size()
	for t in range(0, idx.size() - 2, 3):
		var a := pos[idx[t]]
		var b := pos[idx[t + 1]]
		var c := pos[idx[t + 2]]
		var area := (b - a).cross(c - a).length() * 0.5
		var p := plate[idx[t]]
		var row: Array
		if row_of.has(p):
			row = rows[row_of[p]]
		else:
			row_of[p] = rows.size()
			row = [Vector3.ZERO, 0.0, a, a, body[idx[t]], 1.0, -1]   # centre sum, area, low, high, body, tone, twin
			rows.append(row)
		row[0] += (a + b + c) * (area / 3.0)
		row[1] += area
		row[2] = (row[2] as Vector3).min(a).min(b).min(c)
		row[3] = (row[3] as Vector3).max(a).max(b).max(c)
	var main := {}   # body -> its largest plate
	for i in range(start, rows.size()):
		var row: Array = rows[i]
		var b: int = row[4]
		if not main.has(b) or row[1] > rows[main[b]][1]:
			main[b] = i
	for i in range(start, rows.size()):
		var row: Array = rows[i]
		var width: float = row[1] / maxf((row[3] - row[2]).length(), 1e-9) * k
		var centre: Vector3 = row[0] / row[1] if row[1] > 0.0 else (row[2] + row[3]) * 0.5
		var lead: int = main[row[4]]
		rows[i] = {"c": xf * centre, "area": row[1] * xf.basis.get_scale().x * xf.basis.get_scale().x,
			"lead": lead if width < PLATE_THIN_U else i, "tone": 1.0}


# Gives every plate its tone, mirrored pairs the port plate's; returns how many pairs it found.
static func _tone_plates(rows: Array, span: float, length: float) -> int:
	var tol := length * PLATE_MIRROR_TOL
	var cells := {}   # folded place -> starboard plates there
	for i in rows.size():
		var c: Vector3 = rows[i]["c"]
		if c.z > tol:
			var cell := Vector3i((c / tol).round())
			if not cells.has(cell):
				cells[cell] = []
			(cells[cell] as Array).append(i)
	var pairs := 0
	var twin := {}
	for i in rows.size():
		var c: Vector3 = rows[i]["c"]
		if c.z >= -tol:
			continue
		var want := Vector3(c.x, c.y, -c.z)
		var at := Vector3i((want / tol).round())
		var best := -1
		var best_d := tol
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				for dz in range(-1, 2):
					for j: int in cells.get(at + Vector3i(dx, dy, dz), []):
						var d := (rows[j]["c"] as Vector3).distance_to(want)
						var size: float = rows[j]["area"] / maxf(rows[i]["area"], 1e-12)
						if d < best_d and size > 0.92 and size < 1.087 and not twin.has(j):
							best = j
							best_d = d
		if best >= 0:
			twin[best] = i
			pairs += 1
	for i in rows.size():
		var src: Dictionary = rows[twin.get(i, i)]
		var c: Vector3 = (src["c"] as Vector3) / length
		var roll := float(hash(Vector4i(roundi(c.x * 4096.0), roundi(c.y * 4096.0), roundi(absf(c.z) * 4096.0),
			roundi(float(src["area"]) / (length * length) * 65536.0))) & 0xffff) / 65535.0
		rows[i]["tone"] = 1.0 - span * roll * roll   # squared: most plates keep the paint, a few are clearly older
	for j: int in twin:
		rows[j]["lead"] = rows[twin[j]]["lead"]   # a chamfer follows the same body plate on both sides
	return pairs


# Engine mouths and muzzles (the hp_* hard points) filed under every grid cell their soot reaches.
static func _soot_cells(scene: Node3D, k: float, drive: float, gun: float) -> Dictionary:
	var out := {}
	var cell := SOOT_DRIVE_U / k
	for nd in scene.find_children("hp_*", "Node3D", true, false):
		var extras: Variant = nd.get_meta("extras") if nd.has_meta("extras") else {}
		if not (extras is Dictionary):
			continue
		var kind := str((extras as Dictionary).get("kind", ""))
		if not kind in ["engine", "gun"]:
			continue
		var mouth := float((extras as Dictionary).get("radius", 0.0))
		# a wide bell soots a little past its own lip
		var reach := minf(maxf((SOOT_DRIVE_U if kind == "engine" else SOOT_GUN_U) / k * 0.75, mouth * 1.8), cell)
		var at := _rel_xf(nd as Node3D, scene).origin
		var lo := Vector3i(((at - Vector3.ONE * reach) / cell).floor())
		var hi := Vector3i(((at + Vector3.ONE * reach) / cell).floor())
		for x in range(lo.x, hi.x + 1):
			for y in range(lo.y, hi.y + 1):
				for z in range(lo.z, hi.z + 1):
					var key := Vector3i(x, y, z)
					if not out.has(key):
						out[key] = []
					(out[key] as Array).append([at, reach, drive if kind == "engine" else gun])
	return out


static func _plate_colours(job: Dictionary, rows: Array, soot: Dictionary, k: float, stat: Dictionary) -> PackedByteArray:
	var pos: PackedVector3Array = job["pos"]
	var xf: Transform3D = job["xf"]
	var plate: PackedInt32Array = job["split"]["plate"]
	var row_of: Dictionary = job["row_of"]
	var base: Color = job["base"]
	var had: PackedColorArray = job["had"]   # empty where the surface had no COLOR_0
	var cell := SOOT_DRIVE_U / k
	var out := PackedByteArray()
	out.resize(pos.size() * 4)
	for v in pos.size():
		var i: int = row_of.get(plate[v], -1)   # -1: a vertex no face uses
		var tone: float = rows[rows[i]["lead"]]["tone"] if i >= 0 else 1.0
		if not soot.is_empty():
			var p := xf * pos[v]
			var near: Array = soot.get(Vector3i((p / cell).floor()), [])
			if not near.is_empty():
				var clean := 1.0   # the strongest mouth wins, so a bank of drives never stacks to black
				for s in near:
					var d := p.distance_to(s[0]) / float(s[1])
					if d < 1.0:
						clean = minf(clean, 1.0 - float(s[2]) * (1.0 - d * d) * (1.0 - d * d))
				if clean < 1.0:
					stat["sooted"] += 1
					tone *= clean
		out[v * 4] = roundi(base.r * tone * 255.0)
		out[v * 4 + 1] = roundi(base.g * tone * 255.0)
		out[v * 4 + 2] = roundi(base.b * tone * 255.0)
		out[v * 4 + 3] = roundi((base.a if had.is_empty() else had[v].a) * 255.0)   # the vertex's own slot byte
	return out


# A raw surface (ArrayMesh "_surfaces") with its vertex colours replaced, or added where it had none.
static func _with_colour(surface: Dictionary, rgba: PackedByteArray) -> Dictionary:
	var out := surface.duplicate()
	var count := int(surface["vertex_count"])
	var format := int(surface["format"])
	var want := format | Mesh.ARRAY_FORMAT_COLOR
	var old: PackedByteArray = surface.get("attribute_data", PackedByteArray())
	var stride := RenderingServer.mesh_surface_get_format_attribute_stride(want, count)
	var at := RenderingServer.mesh_surface_get_format_offset(want, count, Mesh.ARRAY_COLOR)
	var data := old.duplicate()
	if want != format:
		# colour is the first attribute, so the others keep their order and only move along by its four bytes
		var was := RenderingServer.mesh_surface_get_format_attribute_stride(format, count) if not old.is_empty() else 0
		data = PackedByteArray()
		data.resize(stride * count)
		for v in count:
			for b in was:
				data[v * stride + 4 + b] = old[v * was + b]
	for v in count:
		data.encode_u32(v * stride + at, rgba.decode_u32(v * 4))
	out["format"] = want
	out["attribute_data"] = data
	return out


func _bake_shield_cage_for_scene(scene: Node3D, code: String, spec: Dictionary, stamp: String, shield_out: String) -> bool:
	HULL.separate_imported_rooms(scene)
	var meshes: Array = []
	_collect_ship_meshes(scene, meshes)
	if meshes.is_empty():
		return false
	var fac := str(spec.get("fac", ""))
	var cls := str(spec.get("cls", ""))
	var k_canon := _canonical_fit_scale(scene, code, fac, cls)
	if not is_finite(k_canon) or k_canon <= 1e-6:
		k_canon = 1.0
	var scale_xf := Transform3D(Basis.from_scale(Vector3(k_canon, k_canon, k_canon)), Vector3.ZERO)
	var frames := {}
	var box_scaled := AABB()
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var f := scale_xf * _rel_xf(mi, scene)
		var bb := f * mi.mesh.get_aabb()
		box_scaled = bb if frames.is_empty() else box_scaled.merge(bb)
		frames[mi] = f
	if frames.is_empty():
		return false
	var faces := HULL.faces_of(scene, meshes, null, frames)
	if faces.is_empty():
		return false
	var raw_geo := SHIELD_CACHE.bake_shield_geometry(box_scaled, faces, Callable(), true)
	if raw_geo.is_empty():
		return false
	var verts_scaled: PackedVector3Array = raw_geo[Mesh.ARRAY_VERTEX]
	var inv_k := 1.0 / k_canon
	var verts_local := PackedVector3Array()
	verts_local.resize(verts_scaled.size())
	for vi in verts_scaled.size():
		verts_local[vi] = verts_scaled[vi] * inv_k
	var local_raw := []
	local_raw.resize(Mesh.ARRAY_MAX)
	local_raw[Mesh.ARRAY_VERTEX] = verts_local
	local_raw[Mesh.ARRAY_INDEX] = raw_geo[Mesh.ARRAY_INDEX]
	var built_mesh: Array = []
	var finished := SHIELD_CACHE.finish_shield_geometry(local_raw, built_mesh)
	if finished.is_empty() or built_mesh.is_empty():
		return false
	return SHIELD_CACHE.save_prebaked(shield_out, built_mesh[0], stamp, CAGE.shape_tag(true))


# Issue 4108: fast lossless V4 upgrade when source_stamp matches existing gen/ships/<code>.scn and gen/tex/*.res.
# Upgrades RSCC -> RSRC pool textures with zero BC7/BC5 re-encode, bakes LOOK.hull() + rooms into the
# existing .scn without re-importing the GLB, and writes gen/shields/<code>.res if missing or stale.
func _upgrade_ship_v4_in_place(code: String, out: String, stamp: String, spec: Dictionary, me: Dictionary) -> void:
	var notes := PackedStringArray()
	recover_backup(out)
	if shared_tex:
		var upgraded_tex := 0
		for f in me.get("tex", []):
			var tp := gen_root.path_join("tex").path_join(str(f))
			recover_backup(tp)
			if is_compressed_res(tp):
				if upgrade_pool_tex_uncompressed(tp):
					upgraded_tex += 1
				else:
					import_failures.append(code + ":tex:" + str(f))
		if upgraded_tex > 0:
			notes.append("%d tex->raw" % upgraded_tex)
	var want_look := bool(spec.get("bake_look", false))
	var expected_look := _expected_look_sig(spec, detail_dir) if want_look else ""
	var need_look := want_look and str(me.get("look_bake", "")) != expected_look
	var need_albedo_mean := int(me.get("albedo_mean_v", 0)) < ALBEDO_MEAN_VER
	var want_shield := bool(spec.get("bake_shield", false))
	var shield_out := gen_root.path_join("shields/%s.res" % code) if want_shield else ""
	if not shield_out.is_empty():
		recover_backup(shield_out)
	var expected_shield_tag := SHIELD_CACHE.prebake_tag(CAGE.shape_tag(true))
	var shield_skipped := bool(me.get("shield_skipped", false)) and str(me.get("shield_tag", "")) == expected_shield_tag
	var need_shield := want_shield and not shield_skipped and (str(me.get("shield", "")) != shield_out
		or str(me.get("shield_tag", "")) != expected_shield_tag
		or not FileAccess.file_exists(shield_out))
	var scene: Node3D = null
	if need_look or need_shield or need_albedo_mean:
		var ps = ResourceLoader.load(out, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		if ps is PackedScene:
			scene = (ps as PackedScene).instantiate() as Node3D
		if scene == null:
			import_failures.append(code + ":upgrade_load")
			return
	if need_look or need_albedo_mean:
		var extra_used: Variant = {} if shared_tex else null
		var look_done := need_look and _bake_scene_v4_look(scene, code, spec, extra_used)
		if look_done or need_albedo_mean:
			_stamp_scene_albedo_means(scene)
			_own(scene, scene)
			var ps_new := PackedScene.new()
			ps_new.pack(scene)
			var tmp_scn := out.get_base_dir().path_join("tmp_%d_%d_%s" % [OS.get_process_id(), Time.get_ticks_usec(), out.get_file()])
			var saved := ResourceSaver.save(ps_new, tmp_scn, ResourceSaver.FLAG_COMPRESS) == OK
			var replaced := saved and _replace_file_atomic(tmp_scn, out)
			if replaced:
				if look_done:
					me["look_bake"] = expected_look
					if shared_tex:
						var tex_set := {}
						var tex_root := gen_root.path_join("tex").simplify_path() + "/"
						for sp_key in ["res", "damage", "wreck"]:
							var sp := str(me.get(sp_key, ""))
							if not sp.is_empty() and FileAccess.file_exists(sp):
								for dep in ResourceLoader.get_dependencies(sp):
									var dp := GRAPH.dep_path(str(dep)).simplify_path()
									if dp.begins_with(tex_root):
										tex_set[dp.get_file()] = true
						if extra_used is Dictionary:
							for tf in extra_used:
								tex_set[str(tf)] = true
						var names: Array = tex_set.keys()
						names.sort()
						me["tex"] = names
					notes.append("look")
				if need_albedo_mean:
					me["albedo_mean_v"] = ALBEDO_MEAN_VER
					notes.append("albedo_mean")
			else:
				if FileAccess.file_exists(tmp_scn):
					DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_scn))
				import_failures.append(code + ":look_save")
	if need_shield:
		if _bake_shield_cage_for_scene(scene, code, spec, stamp, shield_out):
			me["shield"] = shield_out
			me["shield_tag"] = expected_shield_tag
			me.erase("shield_skipped")
			notes.append("shield")
		else:
			# Soft failure matching full build: omit shield row and record skip for this tag so upgrade
			# does not hard-fail v3.txt, block prunes, or loop forever on subsequent runs.
			push_warning("[assets] V4 shield cage bake skipped for %s (runtime fallback will be used)" % code)
			me.erase("shield")
			me["shield_tag"] = expected_shield_tag
			me["shield_skipped"] = true
			notes.append("shield:skipped")
	if scene != null:
		scene.free()
	if not notes.is_empty():
		_save_manifest()
		print("[assets] V4 upgrade %s (%s)" % [code, ", ".join(notes)])


# Issue 4108: recover a target file if an earlier atomic swap was interrupted between
# moving target -> target.bak and moving tmp -> target (also handles legacy bak_*_<file>).
static func recover_backup(target_path: String) -> bool:
	if target_path.is_empty():
		return false
	var bak_path := target_path + ".bak"
	if FileAccess.file_exists(target_path):
		if FileAccess.file_exists(bak_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(bak_path))
		return false
	var dst_abs := ProjectSettings.globalize_path(target_path)
	if FileAccess.file_exists(bak_path):
		var bak_abs := ProjectSettings.globalize_path(bak_path)
		if DirAccess.rename_absolute(bak_abs, dst_abs) == OK:
			push_warning("[assets] recovered interrupted backup %s -> %s" % [bak_path, target_path])
			return true
		return false
	var dir_path := target_path.get_base_dir()
	var base := target_path.get_file()
	var da := DirAccess.open(dir_path)
	if da != null:
		var suffix := "_" + base
		for f in da.get_files():
			if f.begins_with("bak_") and f.ends_with(suffix):
				var legacy_abs := ProjectSettings.globalize_path(dir_path.path_join(f))
				if DirAccess.rename_absolute(legacy_abs, dst_abs) == OK:
					push_warning("[assets] recovered interrupted backup %s -> %s" % [dir_path.path_join(f), target_path])
					return true
				break
	return false


static func recover_backups_in_dir(dir_path: String) -> int:
	var da := DirAccess.open(dir_path)
	if da == null:
		return 0
	var restored := 0
	for f in da.get_files():
		if f.ends_with(".bak"):
			if recover_backup(dir_path.path_join(f.trim_suffix(".bak"))):
				restored += 1
	return restored


static func _replace_file_atomic(tmp_path: String, dst_path: String) -> bool:
	var tmp_abs := ProjectSettings.globalize_path(tmp_path)
	var dst_abs := ProjectSettings.globalize_path(dst_path)
	var bak_path := dst_path + ".bak"
	var bak_abs := ProjectSettings.globalize_path(bak_path)
	var has_bak := false
	if FileAccess.file_exists(dst_path):
		if FileAccess.file_exists(bak_path):
			DirAccess.remove_absolute(bak_abs)
		if DirAccess.rename_absolute(dst_abs, bak_abs) != OK:
			return false
		has_bak = true
	if DirAccess.rename_absolute(tmp_abs, dst_abs) != OK:
		if has_bak and FileAccess.file_exists(bak_path):
			DirAccess.rename_absolute(bak_abs, dst_abs)
		return false
	if has_bak and FileAccess.file_exists(bak_path):
		DirAccess.remove_absolute(bak_abs)
	return true


func _upgrade_remaining_pool_tex() -> void:
	if not shared_tex or out_of_time:
		return
	var dir := gen_root.path_join("tex")
	recover_backups_in_dir(dir)
	var da := DirAccess.open(dir)
	if da == null:
		return
	var upgraded := 0
	for f in da.get_files():
		if not f.ends_with(".res") or f.begins_with("tmp_") or f.begins_with("bak_"):
			continue
		var p := dir.path_join(f)
		if is_compressed_res(p):
			if upgrade_pool_tex_uncompressed(p):
				upgraded += 1
			else:
				import_failures.append("tex:" + f)
	if upgraded > 0:
		print("[assets] V4 upgraded %d remaining pool textures to raw RSRC" % upgraded)


func _prune_stale_shields() -> void:
	if _prune_blocked("stale shield"):
		return
	var dir := gen_root.path_join("shields")
	var da := DirAccess.open(dir)
	if da == null:
		return
	for f in da.get_files():
		if not f.ends_with(".res") or f.begins_with("tmp_") or f.begins_with("bak_"):
			continue
		var p := dir.path_join(f)
		var code := f.trim_suffix(".res")
		var e = manifest["ships"].get(code)
		if e is Dictionary and str(e.get("shield", "")) == p:
			continue
		if e is Dictionary and int(e.get("v", 0)) == GEN_VERSION and str(e.get("src", "")) == source_stamp(ships_base, code):
			if DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK:
				print("[assets] removed stale shield mesh %s" % p)


# The prunes run only on a refresh that proves its manifest describes everything (issue 3081, issue 4043).
func _prune_blocked(what: String) -> bool:
	if not start_manifest_ok:
		print("[assets] %s prune skipped: the run began without a readable manifest" % what)
		return true
	if not import_failures.is_empty():
		print("[assets] %s prune skipped: imports failed this run: %s" % [what, ", ".join(PackedStringArray(import_failures))])
		return true
	if out_of_time or manifest.has("next_ship"):
		print("[assets] %s prune skipped: the ship scan is unfinished" % what)
		return true
	return false


# Issue 3081: a hull re-exported without breach parts or wreck chunks loses its manifest's damage and wreck rows, but the
# old scene files stayed in gen/damage and gen/wreck (19 of each on the PC, Dec 6). Nothing loads them, yet the export
# packed them, and they still named maps the package no longer carries. This removes such a scene only when the refresh
# proves it was replaced on purpose (Artoo on PR 3088): the run began from a readable manifest and imported everything it
# tried, the hull has a current row (this generator, this source stamp) that names no such part, and the hull's folder
# holds no such part glb. Anything else keeps the file and prints why.
func _prune_stale_parts() -> void:
	if _prune_blocked("stale part"):
		return
	for d in ["damage", "wreck"]:
		var dir := gen_root.path_join(d)
		var da := DirAccess.open(dir)
		if da == null:
			continue
		for f in da.get_files():
			var suffix := "_%s.scn" % d
			if not f.ends_with(suffix):
				continue
			var p := dir.path_join(f)
			var code := f.trim_suffix(suffix)
			var e = manifest["ships"].get(code)
			var why := ""
			if not (e is Dictionary):
				why = "no manifest row for " + code
			elif str(e.get(d, "")) == p:
				continue   # the row names it: in use
			elif int(e.get("v", 0)) != GEN_VERSION or str(e.get("src", "")) != source_stamp(ships_base, code):
				why = "the row for %s is not current" % code
			elif FileAccess.file_exists(ships_base.path_join(code).path_join(code + "_" + d + ".glb")):
				why = "%s still has a %s glb" % [code, d]
			if why != "":
				print("[assets] kept %s (%s)" % [p, why])
			elif DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK:
				print("[assets] removed stale %s scene %s (%s has a current row with no %s part)" % [d, p, code, d])


# Issue 4043: a gen/hi max-detail scene goes once its code's A4 ship scene is current (this generator, this source stamp,
# the file there), because ShipView loads gen/ships first. A hi row with no current A4 ship stays.
func _prune_superseded_hi() -> void:
	if not prune_hi or not (manifest.get("hi") is Dictionary) or manifest["hi"].is_empty() or _prune_blocked("superseded hi"):
		return
	var changed := false
	for code_var in manifest["hi"].keys():
		var code := str(code_var)
		if code.is_empty() or code == "." or code == ".." or code != code.get_file():
			continue
		var e = manifest["ships"].get(code)
		if not (e is Dictionary) or int(e.get("v", 0)) != GEN_VERSION or not FileAccess.file_exists(str(e.get("res", ""))) \
				or str(e.get("src", "")) != source_stamp(ships_base, code):
			continue
		var row = manifest["hi"][code]
		var p := str(row.get("res", "")) if row is Dictionary else ""
		var clean_p := p.simplify_path()
		var expected := gen_root.path_join("hi/%s.scn" % code).simplify_path()
		if clean_p != expected:
			continue
		if FileAccess.file_exists(clean_p) and DirAccess.remove_absolute(ProjectSettings.globalize_path(clean_p)) != OK:
			print("[assets] kept %s (it could not be removed)" % clean_p)
			continue
		manifest["hi"].erase(code)
		changed = true
		print("[assets] removed superseded max-detail scene %s (the A4 ship %s is current)" % [clean_p, code])
	if changed:
		_save_manifest()


# Issue 4043: a pool file no ship row or surviving generated resource names goes on a clean refresh.
func _prune_stale_tex() -> void:
	var dir := gen_root.path_join("tex")
	var da := DirAccess.open(dir)
	if da == null or _prune_blocked("stale texture"):
		return
	var keep := {}
	for faction: String in LOOK.HULL_SURFACE.PROFILES:
		for out: String in _micro_outs(faction).values():
			keep[out.get_file()] = true   # issue 4396: LOOK.micro_arrays() finds these by name, whatever the manifest says
	for code in manifest["ships"]:
		var e = manifest["ships"][code]
		if e is Dictionary:
			for f in e.get("tex", []):
				keep[str(f)] = true
	var tex_root := dir.simplify_path() + "/"
	for rp: String in GRAPH.resource_roots(gen_root):
		if rp.simplify_path().begins_with(tex_root):
			continue
		for dep in ResourceLoader.get_dependencies(rp):
			var dp := GRAPH.dep_path(str(dep)).simplify_path()
			if dp.begins_with(tex_root):
				keep[dp.get_file()] = true
	var removed := 0
	for f in da.get_files():
		if f.get_extension() == "res" and not keep.has(f) and DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(f))) == OK:
			removed += 1
	if removed > 0:
		print("[assets] removed %d stale pool textures from %s" % [removed, dir])


# ---------------------------------------------------------------- micro-materials (issue 4396)

# A Texture2DArray that can be saved with no graphics device. A headless build runs on a renderer that keeps no layer pixels,
# so Godot would save an empty array. This one hands the saver the images it was made from. The file is a plain Texture2DArray:
# the saver writes the engine class, and _get("script") hides this script from it.
class MicroArray extends Texture2DArray:
	var layers: Array[Image] = []

	func _get(what: StringName) -> Variant:
		if what == &"_images":
			return layers
		if what == &"script":
			return instance_from_id(0)   # a null of type Object: "no script" (a plain null would mean "ask the class")
		return null


# Bakes each faction's five micro-material tiles (tools/recipe/make_micro_libs.py) into two arrays the hull shader reads by slot:
# gen/tex/micro_<stem>_a.res (tint and roughness) and micro_<stem>_n.res (normal and cavity), both linear BC7 with every mip.
# Godot's own layered importer is never used: its mips cannot carry the roughness the normals turn into. A faction is baked again
# only when a tile's bytes, its roughness pivot or this method changes, or when either file is not the one that was written: the
# manifest keeps both files' hashes. The game's six factions are walked, not the library's list, so one the library forgot fails.
# A ship folder and a cache that never had micro-materials (a check's own) have nothing to bake. Returns true only when all six
# are good; a tile or a list that is missing or broken goes to import_failures, which also stops every prune, and micro_owed keeps
# the refresh from exiting 0.
func bake_micro_arrays() -> bool:
	micro_owed = false
	var src := ships_base.path_join("micro")
	var lib_path := src.path_join("micro_libs.json")
	if not _micro_required():
		return true
	micro_owed = true
	var lib = _read_json(lib_path)
	var factions: Dictionary = lib["factions"] if lib is Dictionary and lib.get("factions") is Dictionary else {}
	if not factions.get("shared") is Dictionary:
		push_error("[assets] %s is not a micro library" % lib_path)
		import_failures.append("micro")
		return false
	var rows: Dictionary = manifest["micro"] if manifest.get("micro") is Dictionary else {}
	manifest["micro"] = rows
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(gen_root.path_join("tex")))
	var ok := true
	var baked := 0
	for faction: String in LOOK.HULL_SURFACE.PROFILES:
		var stem := FactionIds.stem(faction)
		var tiles := _micro_tiles(src, factions.get(faction), factions["shared"])
		var key := _micro_key(tiles, faction)
		var outs := _micro_outs(faction)
		recover_backup(outs["a"])
		recover_backup(outs["n"])
		if not force and _micro_whole(rows.get(stem)) and rows[stem] == _micro_row(key, outs):
			continue
		# A slice always bakes one stale faction, so a slow machine still gets through all six.
		if baked > 0 and max_s > 0.0 and (Time.get_ticks_msec() - t_start) / 1000.0 > max_s:
			out_of_time = true
			return false
		baked += 1
		var t0 := Time.get_ticks_msec()
		rows.erase(stem)   # until both files are in place
		var row := _micro_row(key, outs) if not key.is_empty() and _bake_micro_pair(tiles, _micro_pivot(faction), outs) else {}
		if not _micro_whole(row):
			push_error("[assets] micro-materials for %s could not be baked" % faction)
			import_failures.append("micro:" + stem)
			ok = false
			continue
		rows[stem] = row
		_save_manifest()
		print("[assets] micro-materials %s (%d ms)" % [stem, Time.get_ticks_msec() - t0])
	micro_owed = not ok
	return ok


# A faction's two files.
func _micro_outs(faction: String) -> Dictionary:
	var at := gen_root.path_join("tex/micro_%s_" % FactionIds.stem(faction))
	return {"a": at + "a.res", "n": at + "n.res"}


# Whether micro-materials belong here: the ship folder has a place for them, or the cache was given some (the manifest has the key,
# or an array is on disk). Then a library that cannot be read is a fault.
func _micro_required() -> bool:
	return manifest.has("micro") or DirAccess.dir_exists_absolute(ships_base.path_join("micro")) \
		or LOOK.HULL_SURFACE.PROFILES.keys().any(func(faction: String) -> bool:
			return _micro_outs(faction).values().any(func(out: String) -> bool: return FileAccess.file_exists(out)))


# What the manifest holds for a baked faction: what it was made from, and the two files as they are on disk ("" for none).
static func _micro_row(key: String, outs: Dictionary) -> Dictionary:
	return {"key": key, "a": FileAccess.get_sha256(outs["a"]) if FileAccess.file_exists(outs["a"]) else "",
		"n": FileAccess.get_sha256(outs["n"]) if FileAccess.file_exists(outs["n"]) else ""}


# A row whose three hashes are all there: a file that is missing or cannot be read has none, and never counts as unchanged.
# Digits only: is_valid_hex_number() would take a sign for one of the 64.
static func _micro_whole(row: Variant) -> bool:
	return row is Dictionary and ["key", "a", "n"].all(func(k: String) -> bool:
		return row.get(k) is String and row[k].length() == 64 and row[k].lstrip("0123456789abcdefABCDEF").is_empty())


# The slot a library entry names, or -1. JSON gives whole numbers as floats, and int() would turn -0.5, "0" and true into slots.
static func _micro_slot(raw: Variant) -> int:
	if not (raw is int or raw is float and is_finite(raw) and raw == floorf(raw)):
		return -1
	return int(raw) if raw >= 0 and raw < LOOK.MICRO_LAYERS else -1


# The five layers in slot order, each [tint and roughness png, normal and cavity png], or [] when the list does not fill every
# slot exactly once with both. own is null for a faction the library does not name.
static func _micro_tiles(src: String, own: Variant, shared: Dictionary) -> Array:
	var tiles: Array = []
	for i in LOOK.MICRO_LAYERS:
		tiles.append([])
	for part: Variant in [own, shared]:
		if not part is Dictionary or not part.get("materials") is Array:
			return []
		for m: Variant in part["materials"]:
			var slot := _micro_slot(m.get("slot")) if m is Dictionary else -1
			if slot < 0 or not tiles[slot].is_empty() or not m.get("files") is Dictionary:
				return []
			for kind in ["a", "n"]:
				var file: Variant = m["files"].get(kind)
				if not file is Dictionary or not file.get("file") is String or file["file"].is_empty():
					return []
				tiles[slot].append(src.path_join(file["file"]))
	return [] if tiles.has([]) else tiles


# The roughness a tile's "no change" stands for when its relief is turned into roughness: the middle of the faction's own paint.
static func _micro_pivot(faction: String) -> float:
	return float(LOOK.HULL_SURFACE.PROFILES[FactionIds.canon(faction)]["rough"][0])


# Everything the two files depend on, or "" when a tile is missing.
static func _micro_key(tiles: Array, faction: String) -> String:
	if tiles.is_empty():
		return ""
	var parts := [MICRO_BAKE_VER, TEX_MIP_VER, _micro_pivot(faction)]
	for pair: Array in tiles:
		if not FileAccess.file_exists(pair[0]) or not FileAccess.file_exists(pair[1]):
			return ""
		parts.append_array([FileAccess.get_sha256(pair[0]), FileAccess.get_sha256(pair[1])])
	return JSON.stringify(parts).sha256_text()


static func _micro_png(path: String) -> Image:
	var img := Image.new()
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img


func _bake_micro_pair(tiles: Array, pivot: float, outs: Dictionary) -> bool:
	var a_layers: Array[Image] = []
	var n_layers: Array[Image] = []
	for pair: Array in tiles:
		var a := _micro_png(pair[0])
		var n := _micro_png(pair[1])
		if a == null or n == null or a.get_size() != n.get_size() or (not a_layers.is_empty() and a.get_size() != a_layers[0].get_size()):
			return false
		a = micro_rough_mips(a, n, pivot)
		n.generate_mipmaps()   # plain data; hull_slope() rebuilds the normal's length
		if a.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) != OK or n.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) != OK:
			return false
		a_layers.append(a)
		n_layers.append(n)
	return _save_micro(a_layers, outs["a"]) and _save_micro(n_layers, outs["n"])


# A tint and roughness tile with its whole mip chain. Tint and roughness change are linear data, so each level is a plain
# average. On top, each level's roughness change grows by what the normals averaged away at that level are worth (toksvig_mips,
# issue 4372), measured about the faction's own roughness. rgb = tint / 2, a = 0.5 + roughness change * 2.
static func micro_rough_mips(a: Image, normal: Image, pivot: float) -> Image:
	var out := a.duplicate() as Image
	out.convert(Image.FORMAT_RGBA8)
	var rough := Image.create_empty(out.get_width(), out.get_height(), false, Image.FORMAT_RGBA8)
	var texels := out.get_data()
	var green := PackedByteArray()   # change byte -> roughness byte
	green.resize(256)
	for b in 256:
		green[b] = clampi(roundi(pivot * 255.0 + (b - 127.5) * 0.5), 0, 255)
	var data := rough.get_data()
	for i in range(3, texels.size(), 4):
		data[i - 2] = green[texels[i]]
	rough.set_data(out.get_width(), out.get_height(), false, Image.FORMAT_RGBA8, data)
	var spread := toksvig_mips(rough, normal).get_data()
	rough.generate_mipmaps()
	var plain := rough.get_data()
	out.generate_mipmaps()
	texels = out.get_data()
	for i in range(out.get_mipmap_offset(1) + 3, texels.size(), 4):
		var gain := spread[i - 2] - plain[i - 2]
		if gain > 0:
			texels[i] = mini(texels[i] + gain * 2, 255)
	return Image.create_from_data(out.get_width(), out.get_height(), true, Image.FORMAT_RGBA8, texels)


# Written beside the target, read back as the game will read it, then swapped in whole.
static func _save_micro(layers: Array[Image], path: String) -> bool:
	var made := MicroArray.new()
	if made.create_from_images(layers) != OK:
		return false
	made.layers = layers
	var tmp := path.get_base_dir().path_join("tmp_" + path.get_file())
	if ResourceSaver.save(made, tmp) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	var back := ResourceLoader.load(tmp, "", ResourceLoader.CACHE_MODE_IGNORE) as Texture2DArray
	if back == null or back.get_script() != null or back.get_layers() != layers.size() or back.get_format() != layers[0].get_format() \
			or back.get_width() != layers[0].get_width() or not back.has_mipmaps():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	if not _replace_file_atomic(tmp, path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	return true


# Shared by the builder and the install readback. The new stamp format also refreshes older ship scenes once.
static func source_stamp(base: String, code: String) -> String:
	var dir := base.path_join(code)
	var sources := {}
	for suf in ["", "_damage", "_wreck"]:
		var file_name: String = code + suf + ".glb"
		var glb := dir.path_join(file_name)
		var file := FileAccess.open(glb, FileAccess.READ)
		if file == null:
			continue
		sources[file_name] = [FileAccess.get_modified_time(glb), file.get_length(), FileAccess.get_sha256(glb)]
		for image: Dictionary in _glb_json(file).get("images", []):
			var uri := ShipSourceImages.external_image_path(image)
			if uri.is_empty() or sources.has(uri):
				continue
			var path := dir.path_join(uri)
			var map := FileAccess.open(path, FileAccess.READ)
			sources[uri] = [FileAccess.get_modified_time(path), map.get_length(), FileAccess.get_sha256(path)] if map != null else []
	return JSON.stringify(sources)


static func _glb_json(file: FileAccess) -> Dictionary:
	# Read only the first (JSON) chunk. The binary chunk can hold the hull and all its baked maps.
	if file.get_length() < 20 or file.get_32() != 0x46546C67 or file.get_32() != 2:
		return {}
	file.seek(12)
	var size := file.get_32()
	if file.get_32() != 0x4E4F534A or size > file.get_length() - file.get_position():
		return {}
	var json = JSON.parse_string(file.get_buffer(size).get_string_from_utf8())
	return json if json is Dictionary else {}


# one line per A4 ship as the game will load it: skins, heavy skins, hard points, breach holes and heavies, wreck chunks
func _check_a4_ships() -> void:
	var n := 0
	for code in manifest.get("ships", {}):
		if not _row_current(code) or import_failures.has(code):
			print("[assets] check %s skipped: this run could not bring it up to date" % code)
			n += 1
			continue
		var e: Dictionary = manifest["ships"][code]
		var c := {"skin": 0, "heavy": 0, "hp": 0, "hole": 0, "hvy": 0, "chunks": 0, "mesh": 0}
		var parts := [[str(e.get("res", "")), "ship"], [str(e.get("damage", "")), "damage"], [str(e.get("wreck", "")), "wreck"]]
		var ok := true
		for pr in parts:
			if pr[0] == "":
				continue
			var ps = load(pr[0])
			if not (ps is PackedScene):
				ok = false
				continue
			var root: Node = (ps as PackedScene).instantiate()
			for nd in root.find_children("*", "", true, false):
				var nm := str(nd.name)
				if pr[1] == "ship":
					if nm.begins_with("skin_"):
						c["heavy" if nm.ends_with("_heavy") else "skin"] += 1
					elif nm.begins_with("hp_"):
						c["hp"] += 1
					elif nd is MeshInstance3D:
						c["mesh"] += 1
				elif pr[1] == "damage":
					if nm.ends_with("_hole"):
						c["hole"] += 1
					elif nm.ends_with("_heavy"):
						c["hvy"] += 1
				elif nd is MeshInstance3D:
					c["chunks"] += 1
			root.free()
		n += 1
		print("[assets] check %s loads=%s skins=%d heavy_skins=%d hardpoints=%d hull_meshes=%d holes=%d heavies=%d wreck_chunks=%d" % [code, str(ok), c["skin"], c["heavy"], c["hp"], c["mesh"], c["hole"], c["hvy"], c["chunks"]])
	print("[assets] check: %d A4 ships in the manifest" % n)


# Godot 4.7.2 includes normal and paint error in the LOD keys. On dense painted
# hulls that can keep even the first halving out of reach at battle distance.
# Change only the switch distances. A constant instance bias loses close detail.
static func _bake_ship_lods(scene: Node3D, code: String, spec: Dictionary) -> void:
	var cls := str(spec.get("cls", ""))
	if cls.is_empty() or cls.to_lower() in ["station", "beacon"]:
		return
	var fit := _canonical_fit_scale(scene, code, str(spec.get("fac", "")), cls)
	if cls == "Squadron":
		fit *= HT.craft_length() / HT.drawn_length(code, cls)
	var scales := {}
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh is ArrayMesh:
			var axes := _rel_xf(mi, scene).basis.get_scale().abs()
			var scale := fit * maxf(axes.x, maxf(axes.y, axes.z))
			scales[mi.mesh] = minf(scales.get(mi.mesh, INF), scale)
	for mesh: ArrayMesh in scales:
		# One pixel at distance 36 in the 1080p, 45 degree proof. Leave room
		# beyond cam26 for offset turrets. Space successive halvings apart.
		var first := 36.0 * 2.0 * tan(deg_to_rad(22.5)) / (1080.0 * maxf(scales[mesh], 0.001))
		var surfaces: Array = mesh.get("_surfaces")
		for i in surfaces.size():
			var lods: Array = surfaces[i].get("lods", [])
			# Godot 4.7.2 packs indices 0..65535 into two bytes, inclusive.
			var stride := 2 if mesh.surface_get_array_len(i) <= 65536 else 4
			for j in range(0, lods.size(), 2):
				# Retain native error weight for sparse levels. A large jump
				# that would erase a fitting must still wait until far away.
				var tris := float(lods[j + 1].size()) / (3 * stride)
				var weight := clampf(sqrt(64.0 / tris), 0.08, 1.0)
				var native := float(lods[j])
				var adjusted := Vector2(first * pow(1.4, j / 2), native * weight).length()
				# Smooth hulls may already have several cheap levels at cam60.
				# Keep those transitions outside the close band, in strict order.
				lods[j] = maxf(first * (1.0 + 0.03 * j), minf(native, adjusted))
		mesh.set("_surfaces", surfaces)


# used: null writes the maps inline; a Dictionary puts them in the gen/tex pool and gathers the pool file names.
func _glb_to_scene(path: String, out: String, name: String, used: Variant = null,
		spec: Dictionary = {}, shield_out := "", stamp := "", bake_out: Dictionary = {}) -> bool:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if append_ship_glb(doc, path, st) != OK:
		push_warning("glTF not loaded: " + path)
		return false
	var compressed := {}
	var mine: Variant = {} if used is Dictionary else null
	for m in st.get_materials():
		if m is BaseMaterial3D and not _compress_material(m as BaseMaterial3D, compressed, mine):
			return false
	for mesh in st.get_meshes():
		# In 4.7.2 the second (split) angle is ignored. Keep the authored merge policy.
		mesh.get_mesh().generate_lods(60.0, 25.0, [])
	var scene := doc.generate_scene(st) as Node3D
	scene.name = name
	_bake_ship_lods(scene, name, spec)
	var look_ok := false
	if bool(spec.get("bake_look", false)):
		look_ok = _bake_scene_v4_look(scene, name, spec, mine)
	_stamp_scene_albedo_means(scene)
	_own(scene, scene)
	var ps := PackedScene.new()
	ps.pack(scene)
	var ok := ResourceSaver.save(ps, out, ResourceSaver.FLAG_COMPRESS) == OK
	var shield_ok := false
	if ok and bool(spec.get("bake_shield", false)) and not shield_out.is_empty():
		shield_ok = _bake_shield_cage_for_scene(scene, name, spec, stamp, shield_out)
	scene.free()
	if not bake_out.is_empty():
		bake_out["look_ok"] = look_ok
		bake_out["shield_ok"] = shield_ok
	if ok and mine is Dictionary:
		# The scene must name each pool file as an external resource, never carry a copy.
		var deps := "\n".join(ResourceLoader.get_dependencies(out)) + "\n"
		for f in mine:
			if not ("/%s\n" % f) in deps:
				push_warning("%s does not reference its pool texture %s" % [out, f])
				ok = false
			used[f] = true
	return ok


static func append_ship_glb(doc: GLTFDocument, path: String, state: GLTFState) -> Error:
	state.base_path = path.get_base_dir()
	# Set the key first: reading a key that was never set prints an engine error on every good import (Artoo, PR 1103).
	state.set_additional_data(&"ship_image_error", null)
	var source_images := ShipSourceImages.new()
	GLTFDocument.register_gltf_document_extension(source_images)
	var result := doc.append_from_file(path, state)
	GLTFDocument.unregister_gltf_document_extension(source_images)
	if state.get_additional_data(&"ship_image_error") != null:
		return ERR_FILE_CANT_READ
	return result


class ShipSourceImages extends GLTFDocumentExtension:
	static func external_image_path(image: Dictionary) -> String:
		var uri := str(image.get("uri", ""))
		return "" if uri.is_empty() or uri.begins_with("data:") else uri.uri_decode().simplify_path()

	func _import_preflight(state: GLTFState, _extensions: PackedStringArray) -> Error:
		# Godot resolves external image URIs through ResourceLoader first. A stale editor
		# import can put the old hull's paint on the new UVs, even in a fresh ship cache.
		for image: Dictionary in state.json.get("images", []):
			var image_path := external_image_path(image)
			if image_path.is_empty():
				continue
			var path := state.base_path.path_join(image_path)
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				push_warning("Ship map could not be read: " + path)
				state.set_additional_data(&"ship_image_error", path)
				return ERR_FILE_CANT_READ
			var ext := path.get_extension().to_lower()
			var mime := str(image.get("mimeType", "image/" + ("jpeg" if ext == "jpg" else ext)))
			image["uri"] = "data:%s;base64,%s" % [mime, Marshalls.raw_to_base64(bytes)]
		return OK


# Stage 7 material names survive GLB import, including Blender's .001 suffix.
# Room separation only stamps fx_authored_interior later in the look bake.
static func ship_map_cap(bm: BaseMaterial3D, prop: String) -> int:
	var tags := bm.resource_name.get_slice(".", 0).to_lower().split("_")
	if "glow" in tags:
		return 1024
	var extras: Variant = bm.get_meta("extras", {})
	if "inside" in tags or "interior" in tags or HULL.interior_material(bm) or (extras is Dictionary and extras.get("ps_inside", 0) == 1):
		return 1024
	if "parts" in tags:
		return 2048
	if prop == "emission_texture":
		return 2048 if "hull" in tags else 1024
	# The hull's packed ORM (also imported as separate slots) must start at the normal's base mip.
	return 4096 if "hull" in tags or prop in ["albedo_texture", "normal_texture"] else 2048


# used_tex: null compresses inline (the gen/hi scenes, VS_SHARED_SHIP_TEX=0); a Dictionary takes each map from the gen/tex
# pool and records the pool file names in it. Returns false if a pool texture could not be written or reloaded.
func _compress_material(bm: BaseMaterial3D, compressed: Dictionary, used_tex: Variant = null, a4 := true) -> bool:
	var pool := gen_root.path_join("tex") + "/"
	# Taken before the loop swaps the maps out. glTF packs roughness in green, often in the same image as AO and metal: every
	# slot that holds that image gets the one Toksvig result, so a hull still carries one ORM file.
	var rough_tex: Texture2D = null
	if bm is ORMMaterial3D or bm.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
		rough_tex = bm.get("orm_texture" if bm is ORMMaterial3D else "roughness_texture") as Texture2D
	var normal_tex: Texture2D = bm.normal_texture if bm.normal_enabled else null
	var paired := _source_image(normal_tex, compressed) if rough_tex != null else null
	for prop in ["albedo_texture", "normal_texture", "orm_texture", "roughness_texture", "metallic_texture", "emission_texture", "ao_texture"]:
		var t = bm.get(prop)
		if t is Texture2D and not (t is CompressedTexture2D):
			if (t as Texture2D).resource_path.begins_with(pool):
				if used_tex is Dictionary:
					used_tex[(t as Texture2D).resource_path.get_file()] = true
				continue   # already a pool texture: never compress it twice
			var normal: bool = prop == "normal_texture"
			var srgb: bool = prop in ["albedo_texture", "emission_texture"]
			var relief: Image = paired if t == rough_tex and not normal and not srgb else null
			var cap := ship_map_cap(bm, prop) if a4 and ship_tex_ver != 0 else 0
			if maxi(t.get_width(), t.get_height()) <= cap:
				cap = 0   # identical encoder input, including small shared fixtures
			var key := [t.get_instance_id(), normal, srgb, normal_tex.get_instance_id() if relief != null else 0, cap]
			if not compressed.has(key):
				var src := _source_image(t, compressed)
				if src == null:
					continue
				var img := src.duplicate() as Image
				var built := _pooled(img, normal, srgb, relief, cap) if used_tex is Dictionary else _compress(img, normal, srgb, relief, cap)
				if built == null:
					return false
				compressed[key] = built
			var done: Texture2D = compressed[key]
			if used_tex is Dictionary:
				if not done.resource_path.begins_with(pool):
					return false
				used_tex[done.resource_path.get_file()] = true
			bm.set(prop, done)
	_stamp_material_albedo_mean(bm)
	return true


# A texture's image as imported. Headless, get_image() hands out the texture's own live image, so compressing that would
# spoil it for the next material that pairs it another way: callers copy before they change it. Kept for one glb.
static func _source_image(t: Texture2D, cache: Dictionary) -> Image:
	if t == null:
		return null
	var key := ["src", t.get_instance_id()]
	if not cache.has(key):
		cache[key] = t.get_image()
	var img: Image = cache[key]
	return null if img == null or img.is_empty() else img


static func stamp_material_albedo_mean(bm: BaseMaterial3D, cache := {}) -> bool:
	if bm == null or bm.albedo_texture == null:
		return false
	var t := bm.albedo_texture
	var key: String = t.resource_path if not t.resource_path.is_empty() else str(t.get_instance_id())
	var mean: Color
	if cache.has(key):
		mean = cache[key]
	else:
		var img := t.get_image()
		if img == null or img.is_empty():
			return false
		mean = A4P.image_mean(img)
		cache[key] = mean
	bm.set_meta("albedo_mean", mean)
	return true


func _stamp_material_albedo_mean(bm: BaseMaterial3D) -> bool:
	return stamp_material_albedo_mean(bm, _albedo_mean_cache)


func _stamp_scene_albedo_means(scene: Node3D) -> int:
	var meshes: Array = []
	_collect_ship_meshes(scene, meshes)
	var seen := {}
	var count := 0
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si) as BaseMaterial3D
			if mat == null:
				continue
			var mid := mat.get_instance_id()
			if seen.has(mid):
				continue
			seen[mid] = true
			if _stamp_material_albedo_mean(mat):
				count += 1
	return count


# Issue 4108: already GPU-compressed BC7/BC5 pool textures start with "RSRC" (uncompressed) instead
# of "RSCC" (ZSTD over BC7/BC5), avoiding 3.67x slower runtime decompression with zero quality loss.
static func is_compressed_res(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 4:
		return false
	var hdr := f.get_buffer(4)
	return hdr.size() == 4 and hdr[0] == 0x52 and hdr[1] == 0x53 and hdr[2] == 0x43 and hdr[3] == 0x43


static func upgrade_pool_tex_uncompressed(tex_path: String) -> bool:
	recover_backup(tex_path)
	if not FileAccess.file_exists(tex_path):
		return false
	if not is_compressed_res(tex_path):
		return true
	var loaded = ResourceLoader.load(tex_path, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE)
	if not (loaded is Texture2D):
		return false
	var img := (loaded as Texture2D).get_image()
	if img == null or img.is_empty():
		return false
	var tmp := tex_path.get_base_dir().path_join("tmp_%d_%d_%s" % [OS.get_process_id(), Time.get_ticks_usec(), tex_path.get_file()])
	if ResourceSaver.save(loaded, tmp, 0) != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		push_warning("pool texture raw upgrade not written: " + tex_path)
		return false
	var shared := _replace_pool_file(tmp, tex_path)
	if shared == null:
		push_warning("pool texture raw upgrade replace failed: " + tex_path)
		return false
	return true


# Issue 4043 / 4108: one immutable pool file per distinct (GEN_VERSION, shape, format, normal, pixel) encoder input,
# stored uncompressed (flags 0, "RSRC") because BC7/BC5 mipmaps are already GPU-compressed.
# A valid existing pool file is NEVER removed or moved (even on --force), unless upgrading legacy "RSCC" -> "RSRC".
# A miss or unreadable/corrupt file encodes via _compress(), validates the temp file before touching the destination,
# swaps via backup-and-restore, and fails closed (returns null) on any error.
# Issue 4372: see pool_key() for what else tells two files apart.
func _pooled(img: Image, normal: bool, srgb := true, paired_normal: Image = null, cap := 0) -> Texture2D:
	_canonical(img, cap)
	var key_file := pool_key(img, normal, srgb, paired_normal, cap)
	var dir := gen_root.path_join("tex")
	var tex_path := dir.path_join(key_file)
	recover_backup(tex_path)
	if FileAccess.file_exists(tex_path):
		if is_compressed_res(tex_path):
			upgrade_pool_tex_uncompressed(tex_path)
		var mode := ResourceLoader.CACHE_MODE_REPLACE if (force and not tex_fresh.has(key_file)) else ResourceLoader.CACHE_MODE_REUSE
		var hit = ResourceLoader.load(tex_path, "Texture2D", mode)
		if hit is Texture2D:
			var hit_img := (hit as Texture2D).get_image()
			if hit_img != null and not hit_img.is_empty():
				tex_fresh[key_file] = true
				return hit
	var tex := _compress(img, normal, srgb, paired_normal, cap)
	var tmp := dir.path_join("tmp_%d_%s" % [OS.get_process_id(), key_file])
	if ResourceSaver.save(tex, tmp, 0) != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		push_warning("pool texture not written: " + tex_path)
		return null
	var shared := _replace_pool_file(tmp, tex_path)
	if shared == null:
		push_warning("pool texture replace failed: " + tex_path)
		return null
	tex_fresh[key_file] = true
	return shared


# The pool file name for one encoder input (img already canonical). Colour and Toksvig maps name how their mips were made, and
# a Toksvig map the normal map it was made with. Only sliced maps leave their old pool keys.
static func pool_key(img: Image, normal: bool, srgb: bool, paired_normal: Image = null, cap := 0) -> String:
	var how := ""
	if not normal and srgb:
		how = "srgb%d|" % TEX_MIP_VER
	elif not normal and paired_normal != null:
		var relief := paired_normal.duplicate() as Image
		_canonical(relief)
		how = "toksvig%d|%d|%d|%d|%s|" % [TEX_MIP_VER, relief.get_width(), relief.get_height(), relief.get_format(), _sha256(relief.get_data())]
	if cap > 0:
		how += "cap%d|%d|" % [SHIP_TEX_VER, cap]
	var head := "%d|%d|%d|%d|%d|%s" % [GEN_VERSION, img.get_width(), img.get_height(), img.get_format(), int(normal), how]
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(head.to_utf8_buffer())
	hc.update(img.get_data())
	return "%s_%s.res" % [hc.finish().hex_encode().left(20), "n" if normal else "c"]


static func _sha256(data: PackedByteArray) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(data)
	return hc.finish().hex_encode()


static func _do_rename(rename_fn: Callable, src: String, dst: String) -> int:
	return int(rename_fn.call(src, dst)) if rename_fn.is_valid() else DirAccess.rename_absolute(src, dst)


static func _do_load_tex(load_fn: Callable, path: String, mode: ResourceLoader.CacheMode) -> Variant:
	return load_fn.call(path, mode) if load_fn.is_valid() else ResourceLoader.load(path, "Texture2D", mode)


static func _restore_pool_backup(rename_fn: Callable, bak_path: String, bak_abs: String, dst_abs: String) -> bool:
	if not FileAccess.file_exists(bak_path):
		return false
	if _do_rename(rename_fn, bak_abs, dst_abs) != OK:
		push_warning("pool texture backup restore failed: " + bak_path)
		return false
	return true


# Validates tmp before touching tex_path; only invoked when tex_path is missing or corrupt. Restores backup and warns on failure.
static func _replace_pool_file(tmp_path: String, tex_path: String, rename_fn: Callable = Callable(), load_fn: Callable = Callable()) -> Texture2D:
	var tmp_abs := ProjectSettings.globalize_path(tmp_path)
	var dst_abs := ProjectSettings.globalize_path(tex_path)
	var check = _do_load_tex(load_fn, tmp_path, ResourceLoader.CACHE_MODE_IGNORE)
	var check_img: Image = (check as Texture2D).get_image() if check is Texture2D else null
	if check_img == null or check_img.is_empty():
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_abs)
		return null
	var bak_path := tex_path + ".bak"
	var bak_abs := ProjectSettings.globalize_path(bak_path)
	var has_bak := false
	if FileAccess.file_exists(tex_path):
		if FileAccess.file_exists(bak_path):
			DirAccess.remove_absolute(bak_abs)
		if _do_rename(rename_fn, dst_abs, bak_abs) != OK:
			if FileAccess.file_exists(tmp_path):
				DirAccess.remove_absolute(tmp_abs)
			return null
		has_bak = true
	if _do_rename(rename_fn, tmp_abs, dst_abs) != OK:
		if has_bak:
			_restore_pool_backup(rename_fn, bak_path, bak_abs, dst_abs)
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_abs)
		return null
	var shared = _do_load_tex(load_fn, tex_path, ResourceLoader.CACHE_MODE_REPLACE)
	var shared_img: Image = (shared as Texture2D).get_image() if shared is Texture2D else null
	if shared_img == null or shared_img.is_empty():
		if FileAccess.file_exists(tex_path):
			DirAccess.remove_absolute(dst_abs)
		if has_bak:
			_restore_pool_backup(rename_fn, bak_path, bak_abs, dst_abs)
		return null
	if has_bak and FileAccess.file_exists(bak_path):
		DirAccess.remove_absolute(bak_abs)
	return shared


func _own(n: Node, owner_node: Node) -> void:
	for c in n.get_children():
		c.owner = owner_node
		_own(c, owner_node)


# ---------------------------------------------------------------- rocks and the backdrop

func _build_rocks() -> void:
	var idxp := repo.path_join("rocks_hi/index.json")
	var dir := "rocks_hi"
	if not FileAccess.file_exists(idxp):
		idxp = repo.path_join("rocks/index.json")
		dir = "rocks"
	if not FileAccess.file_exists(idxp):
		return
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(idxp))
	for set_name in index:
		if not HT.ROCK_TINT.has(set_name):
			continue
		for k in int(index[set_name]):
			var code := "%s%02d" % [set_name, k]
			var out := gen_root.path_join("rocks/%s.res" % code)
			if _current(manifest["rocks"], code, out):
				continue
			var jp := repo.path_join(dir).path_join(code + ".json")
			if not FileAccess.file_exists(jp):
				continue
			var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(jp))
			var d := _decode(j)
			var m := StandardMaterial3D.new()
			m.albedo_color = HT.ROCK_TINT[set_name]
			m.roughness = 0.9 if set_name != "RIC" else 0.55
			m.metallic = 0.0
			if d.has("uv"):
				var nt := _tex(repo.path_join(dir).path_join(code + "_n.webp"), true, false)
				if nt != null:
					m.normal_enabled = true
					m.normal_texture = nt
				var mt := _tex(repo.path_join(dir).path_join(code + "_m.webp"), false, false)
				if mt != null:
					m.ao_enabled = true
					m.ao_texture = mt
			var mesh := _mesh(d, m)
			ResourceSaver.save(mesh, out, ResourceSaver.FLAG_COMPRESS)
			manifest["rocks"][code] = {"v": GEN_VERSION, "res": out, "set": set_name}


func _build_sky() -> void:
	var out := gen_root.path_join("sky.res")
	if not force and manifest["sky"] != "" and FileAccess.file_exists(out) and int(manifest.get("sky_v", 0)) >= GEN_VERSION:
		return
	var cands := [env_dir.path_join("sky_deadstar_8k.png"), repo.path_join("contrib/opus/enginetest/assets/env/sky_deadstar_8k.png"),
		repo.path_join("contrib/opus/enginetest/starfield_4k.png")]
	for p in cands:
		if p != "" and FileAccess.file_exists(p):
			var t := _tex(p)
			if t != null:
				ResourceSaver.save(t, out, ResourceSaver.FLAG_COMPRESS)
				manifest["sky"] = out
				manifest["sky_v"] = GEN_VERSION
				print("[assets] sky from " + p)
				return


# ---------------------------------------------------------------- issue 1542: offline Vulkan shader bank (gen/shaders/)

static func _sb_add(out: Dictionary, code: String, tag: String) -> void:
	if code.is_empty() or not code.contains("shader_type "):
		return
	if not out.has(code):
		out[code] = tag


static func _sb_inject_defines(code: String, defines: String) -> String:
	if defines.is_empty():
		return code
	var rm := code.find("render_mode")
	var nl := code.find("\n", rm if rm >= 0 else code.find("shader_type"))
	if nl < 0:
		return code
	return code.substr(0, nl + 1) + defines + code.substr(nl + 1)


static func collect_production_shaders() -> Dictionary:
	var out := {}
	var was_bank := SKEEP._bank_enabled
	SKEEP.clear_static()
	SKEEP.set_bank_enabled(false)

	var sh_script = load("res://fx/fx_shaders.gd")
	var hull_script = load("res://fx/fx_hull.gd")
	var death_script = load("res://fx/fx_death.gd")
	var weap_script = load("res://fx/fx_weapons.gd")
	var fx_script = load("res://fx/fx.gd")
	var fx_ship_script = load("res://fx/fx_ship.gd")
	var frags_script = load("res://fx/fx_fragments.gd")
	var combat_vfx = load("res://fx/fx_combat_vfx.gd")
	var shield_cage = load("res://fx/fx_shield_cage.gd")
	var fx_special = load("res://fx/fx_special.gd")
	var death_beats = load("res://fx/fx_death_beats.gd")
	var flip_batch = load("res://fx/fx_flipbook_batch.gd")
	var gas_batch = load("res://fx/fx_gas_batch.gd")
	var core_layer = load("res://fx/layers/core.gd")
	var debris_layer = load("res://fx/layers/debris.gd")
	var pilot_layer = load("res://fx/layers/pilot.gd")
	var rupture_layer = load("res://fx/layers/rupture.gd")
	var shield_layer = load("res://fx/layers/shield.gd")
	var sparks_layer = load("res://fx/layers/sparks.gd")
	var burn_layer = load("res://fx/layers/burn_state.gd")
	var conduit = load("res://render/fx_conduit.gd")
	var silhouette = load("res://render/ship_silhouette.gd")

	# 1. Hull exterior, damage, wreck copy, power-down, and interior shaders (fx_hull.gd + fx_death.gd)
	var hull_bases := []
	for feat in hull_script.PROD_FEATURES:
		var fsuf: String = hull_script.feature_suffix(feat)
		var all_fog: bool = feat == 0
		var ext_opaque: String = hull_script.exterior_code(false, false, feat)
		var ext_alpha: String = hull_script.exterior_code(true, false, feat)
		var ext_opaque_bn: String = hull_script.exterior_code(false, true, feat)
		_sb_add(out, ext_opaque, "fx_hull:exterior" + fsuf)
		_sb_add(out, ext_alpha, "fx_hull:exterior_alpha" + fsuf)
		_sb_add(out, ext_opaque_bn, "fx_hull:exterior_bent_normal" + fsuf)
		hull_bases.append([ext_opaque, "opaque" + fsuf, all_fog])
		hull_bases.append([ext_alpha, "alpha" + fsuf, all_fog])
		hull_bases.append([ext_opaque_bn, "opaque_bn" + fsuf, all_fog])
		if feat == 0 or feat == hull_script.FEAT_COAT:
			var ext_alpha_bn: String = hull_script.exterior_code(true, true, feat)
			_sb_add(out, ext_alpha_bn, "fx_hull:exterior_alpha_bent_normal" + fsuf)
			hull_bases.append([ext_alpha_bn, "alpha_bn" + fsuf, all_fog])
	_sb_add(out, hull_script.interior_code(false), "fx_hull:interior_live")
	_sb_add(out, hull_script.interior_code(true), "fx_hull:interior_wreck")
	var sample_dm: ShaderMaterial = hull_script.damage_material(null, Transform3D.IDENTITY, {}, 10.0, false, false)
	# Issue 4174: every source a hull surface can wear, for the nebula's fog override below.
	var hull_worn := {}   # code -> tag
	var cold_hulls := []
	for base_row in hull_bases:
		var bcode: String = base_row[0]
		var blabel: String = base_row[1]
		var fog_modes: Array = [false, true] if bool(base_row[2]) else [true]
		for fog in fog_modes:
			for fixed_wreck in [false, true]:
				var dcode: String = hull_script._damage_code(bcode, fog, fixed_wreck)
				var dtag := "fx_hull:dmg_%s_%s_%s" % [blabel, "nofog" if fog else "fog", "wreck" if fixed_wreck else "live"]
				_sb_add(out, dcode, dtag)
				hull_worn[dcode] = dtag
				if fixed_wreck:
					cold_hulls.append([dcode, "%s_%s" % [blabel, "nofog" if fog else "fog"]])
				else:
					var wcopy_sh: Shader = hull_script.wreck_copy_shader(SKEEP.of(dcode))
					if wcopy_sh != null:
						_sb_add(out, wcopy_sh.code, dtag + "_wreck_copy")
						hull_worn[wcopy_sh.code] = dtag + "_wreck_copy"
					for strain in [false, true]:
						var pm_src := sample_dm.duplicate() as ShaderMaterial
						pm_src.shader = SKEEP.of(dcode)
						var pm: ShaderMaterial = death_script.power_material(pm_src, strain)
						if pm != null and pm.shader != null:
							var ptag := dtag + ("_power_strain" if strain else "_power")
							_sb_add(out, pm.shader.code, ptag)
							hull_worn[pm.shader.code] = ptag
							# Issue 4174: a painted Sunward wreck wears the wreck copy of this lights-out shader, not of the
							# live one (fx.gd prepare_battle_hulls, fx_death.gd _prepare_wreck_surface): the 77/78 bank miss.
							var pcopy_sh: Shader = hull_script.wreck_copy_shader(pm.shader)
							if pcopy_sh != null:
								_sb_add(out, pcopy_sh.code, ptag + "_wreck_copy")
								hull_worn[pcopy_sh.code] = ptag + "_wreck_copy"
	# Issue 4174: the sources world/nebula_hulls.gd puts on a hull-marked material in a nebula. The strike craft's authored
	# skin (render/squadron_craft.gd) always takes one. A damage source takes one when its paint was shaded before the fog
	# policy was set: today that is the nofog row above, byte for byte (_sb_add keeps one), and a header that drifts gets its
	# own row.
	var craft_skin := load("res://render/squadron_craft.gd").SKIN_MAT as ShaderMaterial
	hull_worn[craft_skin.shader.code] = "render:craft_skin"
	var fog_script = load("res://world/nebula_hulls.gd")
	for worn_code in hull_worn:
		_sb_add(out, fog_script.fog_code(str(worn_code)), str(hull_worn[worn_code]) + "_nebula")
	# Issue 4174: the cold wreck rule's copies (render/dead_wreck.gd cold_code), as hulks and field debris wear them: the
	# cut hull (world/hull_debris.gd), its torn faces and rooms, and the board's rock wrecks (world/blocker_visuals.gd).
	var dead_script = load("res://render/dead_wreck.gd")
	cold_hulls.append([hull_script.interior_code(true), "interior"])
	cold_hulls.append([death_script.SLAG, "slag"])
	cold_hulls.append([load("res://world/world_living.gd").WRECK_SHADER.replace("%NOISE%", load("res://world/world_shaders.gd").NOISE), "board_wreck"])
	for cold_pair in cold_hulls:
		_sb_add(out, dead_script.cold_code(str(cold_pair[0])), "dead_wreck:" + str(cold_pair[1]))
	var board = load("res://render/board.gd")
	_sb_add(out, board.hatch_code(), "board:solid_hatch")
	_sb_add(out, board.RELAY_BEAM_SHADER, "board:relay_signal_column")
	_sb_add(out, board.RELAY_CROWN_SHADER, "board:relay_capture_crown")

	# 2. FX shaders, pools, trails, layers, and flipbooks
	for pair in [
		[sh_script.SPRITE, "fx:sprite"],
		[_sb_inject_defines(sh_script.SPRITE, "#define SOFT\n"), "fx:sprite_soft"],
		[sh_script.STREAK, "fx:streak"],
		[sh_script.RING, "fx:ring"],
		[sh_script.RIBBON, "fx:ribbon"],
		[sh_script.ECLIPSE_ARC, "fx:eclipse_arc"],
		[_sb_inject_defines(sh_script.null_lance_code(), "#define NULL_LANCE\n"), "fx:null_lance"],
		[sh_script.NULL_SLUG, "fx:null_slug"],
		[sh_script.SHARD, "fx:shard"],
		[sh_script.hit_fragment_code(frags_script.FINISH_SLOTS), "fx:hit_fragment"],
		[sh_script.hit_fragment_code(frags_script.COMPAT_FINISH_SLOTS), "fx:hit_fragment_compat"],
		[sh_script.DISTORT, "fx:distort"],
		[sh_script.HOLE, "fx:hole"],
		[sh_script.MARK, "fx:mark"],
		[sh_script.IDLE_MOTION, "fx:idle_motion"],
		[sh_script.RCS_JET, "render:rcs_jet"],
		[sh_script.TRAIL, "fx:trail"],
		[sh_script.ship_trail_code(fx_ship_script.TRAIL_PTS), "fx:ship_trail"],
		[weap_script.kit_trail_shader_code(), "fx:kit_trail"],
		[sh_script.CRAFT_TRAIL, "fx:craft_trail"],
		[sh_script.ORDNANCE_CORONA, "fx:ordnance_corona"],
		[sh_script.SHIELD, "fx:shield"],
		[sh_script.TEAR, "fx:tear"],
		[sh_script.tear_strain_code(), "fx:tear_strain"],
		[sh_script.MELT_GLOW, "fx:melt_glow"],
		[weap_script.w2_beam_tube_shader_code(), "fx:w2_beam_tube"],
		[sh_script.W2_MUZZLE_PETALS, "fx:w2_muzzle_petals"],
		[sh_script.DEATH_PARTICLES, "fx:death_particles"],
		[shield_cage.SHADER, "fx:shield_cage"],
		[_sb_inject_defines(shield_cage.SHADER, "#define CAGE_LOW\n"), "fx:shield_cage_low"],
		[shield_cage.REFRACT, "fx:shield_refract"],
		[fx_special.GHOST, "fx:special_ghost"],
		[death_beats.LOOM_SHADER, "fx:death_loom"],
		[death_script.SLAG, "fx:death_slag"],
		[weap_script.DRIVE, "fx:weap_drive"],
		[weap_script.STAR_BODY, "fx:weap_star_body"],
		[debris_layer.PLATE_SHADER, "fx_layers:debris_plate"],
		[sparks_layer.SHADER, "fx_layers:sparks"],
		[burn_layer.SHADER, "fx_layers:burn_state"],
		[conduit.SHADER, "render:fx_conduit"],
		[silhouette.WRITER_SHADER, "render:ship_silhouette_writer"],
		[silhouette.READER_SHADER, "render:ship_silhouette_reader"],
		[rupture_layer.CHITIN, "fx_layers:rupture_chitin"],
		[_sb_inject_defines(pilot_layer._shader(), "#define ROUTE_BAKED\n"), "fx_layers:pilot"],
		[_sb_inject_defines(pilot_layer._shader_add(), "#define ROUTE_BAKED\n"), "fx_layers:pilot_add"],
		[pilot_layer.SEAM_TELL, "fx_layers:pilot_seam_tell"],
	]:
		_sb_add(out, str(pair[0]), str(pair[1]))
	for feat in hull_script.PROD_FEATURES:
		var fsuf: String = hull_script.feature_suffix(feat)
		_sb_add(out, hull_script.intact_code(false, feat), "render:hull_surface_intact" + fsuf)   # issue 4355 / 4979
		_sb_add(out, hull_script.intact_code(true, feat), "render:hull_surface_intact_bent" + fsuf)

	var gas_batched: String = gas_batch.batched_code(sh_script.DAMAGE_PLUME, false)
	for compat_flag in [false, true]:
		var cdef := "#define COMPAT\n" if compat_flag else ""
		var csuf := "_compat" if compat_flag else ""
		_sb_add(out, _sb_inject_defines(sh_script.DAMAGE_PLUME, cdef), "fx:damage_plume" + csuf)
		if not gas_batched.is_empty():
			_sb_add(out, _sb_inject_defines(gas_batched, cdef), "fx:damage_plume_batch" + csuf)
		_sb_add(out, _sb_inject_defines(sh_script.DEATH_FLIPBOOK, cdef), "fx:death_flipbook" + csuf)
		_sb_add(out, _sb_inject_defines(sh_script.DEATH_FLIPBOOK, cdef + "#define ROUTE_BAKED\n"), "fx:death_flipbook_routed" + csuf)
		_sb_add(out, _sb_inject_defines(combat_vfx.SHADER_VOLUMETRIC, cdef), "fx:combat_vfx_vol" + csuf)
		_sb_add(out, _sb_inject_defines(combat_vfx.SHADER_EMISSIVE, cdef), "fx:combat_vfx_add" + csuf)
		_sb_add(out, _sb_inject_defines(core_layer.CORE_FLIPBOOK, cdef), "fx_layers:core" + csuf)

	for pair in [["wound_lip", false], ["wound_lip", true], ["ichor_jet", false], ["rupture_vein", false]]:
		var asset: String = pair[0]
		var gash: bool = pair[1]
		var rdef := "#define LIP\n" if asset == "wound_lip" else ("#define ICHOR\n" if asset == "ichor_jet" else "")
		if gash:
			rdef += "#define GASH\n"
		var rcode: String = rupture_layer.SURFACE.replace("depth_prepass_alpha, ", "") if gash else rupture_layer.SURFACE
		_sb_add(out, _sb_inject_defines(rcode, rdef), "fx_layers:rupture_%s%s" % [asset, "_gash" if gash else ""])

	# Execute real runtime FX builders for weapon flipbook, star body, shield emissive, hull impact, and batched flipbook.
	for compat_flag in [false, true]:
		var fx_inst = fx_script.new()
		fx_inst.compat = compat_flag
		var csuf := "_compat" if compat_flag else ""
		var wsh: Shader = weap_script._weapon_shader(fx_inst)
		if wsh != null:
			_sb_add(out, wsh.code, "fx_weapons:flipbook" + csuf)
		var wrsh: Shader = weap_script._weapon_shader(fx_inst, true)
		if wrsh != null:
			_sb_add(out, wrsh.code, "fx_weapons:flipbook_routed" + csuf)
		var wbsh: Shader = weap_script._weapon_body_shader(fx_inst)
		if wbsh != null:
			_sb_add(out, wbsh.code, "fx_weapons:star_body" + csuf)
		var sesh: Shader = shield_layer._emissive_shader(fx_inst)
		if sesh != null:
			_sb_add(out, sesh.code, "fx_layers:shield_emissive" + csuf)
		var wcode: String = weap_script._weapon_shader_code(fx_inst)
		if not wcode.is_empty():
			var fb_sh: Shader = flip_batch._cached_shader(fx_inst, wcode)
			if fb_sh != null:
				_sb_add(out, fb_sh.code, "fx:flipbook_batch" + csuf)
		var cb_mix_sh: Shader = flip_batch.CombatBatch._cached_shader(fx_inst, combat_vfx.SHADER_VOLUMETRIC, "mix")
		if cb_mix_sh != null:
			_sb_add(out, cb_mix_sh.code, "fx:combat_vfx_batch_mix" + csuf)
		var cb_add_sh: Shader = flip_batch.CombatBatch._cached_shader(fx_inst, combat_vfx.SHADER_EMISSIVE, "add")
		if cb_add_sh != null:
			_sb_add(out, cb_add_sh.code, "fx:combat_vfx_batch_add" + csuf)
		var him: ShaderMaterial = weap_script.hull_impact_material(fx_inst, "")
		if him != null and him.shader != null:
			_sb_add(out, him.shader.code, "fx_weapons:hull_impact" + csuf)
		fx_inst.free()

	# 3. World shaders (world.gd, world_living.gd, ion_storm.gd, nebula_wake.gd, world_planet.gd, world_sky.gd, world_rocks.gd, world_shaders.gd, world_bake.gd)
	var world_script = load("res://world/world.gd")
	var living_script = load("res://world/world_living.gd")
	var ion_script = load("res://world/ion_storm.gd")
	var wake_script = load("res://world/nebula_wake.gd")
	var planet_script = load("res://world/world_planet.gd")
	var sky_script = load("res://world/world_sky.gd")
	var rocks_script = load("res://world/world_rocks.gd")
	var ws_script = load("res://world/world_shaders.gd")
	var hs_sky = load("res://world/sky/hollow_sun_shader.gd")
	var bake_script = load("res://world/world_bake.gd")

	for pair in [
		[world_script.TAIL_SHADER, "world:tail"],
		[world_script.WISP_SHADER, "world:wisp"],
		[world_script.UNDERLAY_SHADER, "world:underlay"],
		[world_script.CLOUD_SHADER.replace("%NOISE%", ws_script.NOISE), "world:cloud"],
		[world_script.DUST_SHADER, "world:dust"],
		[hs_sky.shared_disc_shader(ws_script.DISC), "world:hs_disc"],
		[hs_sky.shared_disc_shader(ws_script.disc_soft()), "world:hs_disc_soft"],
		[hs_sky.shared_haze_shader(ws_script.DISC_HAZE), "world:hs_haze"],
		[hs_sky.shared_lens_shader(ws_script.LENS), "world:hs_lens"],
		[ws_script.DISC, "world_shaders:disc"],
		[ws_script.disc_soft(), "world_shaders:disc_soft"],
		[ws_script.DISC_HAZE, "world_shaders:disc_haze"],
		[ws_script.LENS, "world_shaders:lens"],
		[ws_script.ROCK, "world_shaders:rock"],
		[rocks_script.ROCK_SHADER, "world_rocks:rock"],
		[sky_script.SKY, "world_sky:sky"],
		[sky_script.SKY_PREVIEW, "world_sky:sky_preview"],
		[sky_script.PANORAMA_SKY, "world_sky:panorama"],
		[bake_script._bake_target_code(sky_script.bake_code(), false), "world_sky:bake_sdr"],
		[bake_script._bake_target_code(sky_script.bake_code(), true), "world_sky:bake_hdr"],
		[planet_script.SPHERE, "world_planet:sphere"],
		[planet_script.ATMO, "world_planet:atmo"],
		[planet_script.RING, "world_planet:ring"],
		[planet_script.ROCKY_SURFACE, "world_planet:rocky_surface"],
		[planet_script.ROCKY_CLOUDS, "world_planet:rocky_clouds"],
		[planet_script.BOARD_SURFACE, "world_planet:board_surface"],
		[bake_script._bake_target_code(planet_script.bake_code(), false), "world_planet:bake_sdr"],
		[bake_script._bake_target_code(planet_script.bake_code(), true), "world_planet:bake_hdr"],
		[wake_script.field_shader(wake_script.HIGH_POINTS), "world:nebula_wake_high"],
		[wake_script.field_shader(wake_script.LOW_POINTS), "world:nebula_wake_low"],
		[living_script.WRECK_SHADER.replace("%NOISE%", ws_script.NOISE), "world_living:wreck"],
		[living_script.DUST_SHADER, "world_living:dust"],
		[living_script.WELL_SHADER, "world_living:well"],
		[living_script.INFALL_SHADER, "world_living:infall"],
		[ion_script.FILAMENT, "world_ion:filament"],
		[ion_script.MOTES, "world_ion:motes"],
		[ion_script.CORONA, "world_ion:corona"],
	]:
		_sb_add(out, str(pair[0]), str(pair[1]))

	for storm in [false, true]:
		var sname := "storm" if storm else "nebula"
		var fog_c: String = living_script._fog_shader(storm)
		_sb_add(out, fog_c, "world_living:fog_" + sname)
		if not storm:
			for pts in [wake_script.HIGH_POINTS, wake_script.LOW_POINTS]:
				_sb_add(out, wake_script.into_fog(fog_c, pts), "world_living:fog_%s_wake_%d" % [sname, pts])
		for high in [false, true]:
			for cached_noise in [false, true]:
				var gas_c: String = living_script._gas_card_shader(storm, high, cached_noise)
				var gtag := "world_living:gas_%s_%s_%s" % [sname, "hi" if high else "lo", "lat" if cached_noise else "raw"]
				_sb_add(out, gas_c, gtag)
				if not storm:
					for pts in [wake_script.HIGH_POINTS, wake_script.LOW_POINTS]:
						_sb_add(out, wake_script.into_cards(gas_c, pts), gtag + "_wake_%d" % pts)

	# 4. Campaign map 3D shaders (map3d_shaders.gd + map3d_system.gd + map3d.gd)
	var map_sh = load("res://ui/campaign/map3d_shaders.gd")
	var map_sys = load("res://ui/campaign/map3d_system.gd")
	for k in map_sys.CODES:
		_sb_add(out, str(map_sys.CODES[k]), "map3d:" + str(k))
	_sb_add(out, map_sh.map_sky(), "map3d:map_sky")
	_sb_add(out, map_sh.briefing_world(), "map3d:briefing_world")
	_sb_add(out, map_sh.briefing_clouds(), "map3d:briefing_clouds")
	_sb_add(out, map_sh.hollow_rock(), "map3d:hollow_rock")
	for split in [false, true]:
		var dh: String = map_sh.dead_hull(split)
		_sb_add(out, dh, "map3d:dead_hull_%s" % ("split" if split else "whole"))
		_sb_add(out, dh.replace("METALLIC = 0.08;", "METALLIC = min(metal, 0.08);"),
			"map3d:dead_hull_metal_%s" % ("split" if split else "whole"))
	var map_planet_code: String = planet_script.SPHERE.replace(
		"uniform float light = 1.0;", "uniform float light = 1.0;\nuniform float map_floor = 0.0;"
	).replace("ALBEDO = col * light;", "ALBEDO = (col + ground * map_floor) * light;")
	_sb_add(out, map_planet_code, "map3d:planet_surface")

	# Pick up any auxiliary shaders touched through SKEEP during builder execution.
	for kept in SKEEP.kept_codes():
		_sb_add(out, str(kept), "runtime:kept")

	SKEEP.clear_static()
	SKEEP.set_bank_enabled(was_bank)
	hull_script.clear_shader_cache()
	load("res://fx/fx_atlas_stock.gd").clear_static()
	return out


# Returns 0 when unchanged on disk, 1 when written, -1 on write error.
static func _write_text_if_changed_status(path: String, text: String) -> int:
	if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path) == text:
		return 0
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null or not f.store_string(text):
		return -1
	f.flush()
	return 1 if f.get_error() == OK else -1


static func _write_text_if_changed(path: String, text: String) -> bool:
	return _write_text_if_changed_status(path, text) >= 0


static func build_shader_bank(shaders_dir: String) -> Dictionary:
	var abs_dir := ProjectSettings.globalize_path(shaders_dir)
	if DirAccess.make_dir_recursive_absolute(abs_dir) != OK:
		return {"ok": false, "error": "cannot create " + shaders_dir, "count": 0}
	var collected := collect_production_shaders()
	if collected.is_empty():
		return {"ok": false, "error": "collected 0 production shaders", "count": 0}
	var by_id := {}   # s_<sha256_16> -> {sha256, code, source}
	for code_var in collected:
		var code := str(code_var)
		var full_hash := SKEEP.shader_hash(code)
		var id := "s_" + full_hash.left(16)
		if by_id.has(id) and str(by_id[id]["sha256"]) != full_hash:
			return {"ok": false, "error": "sha256_16 collision on " + id, "count": 0}
		by_id[id] = {"sha256": full_hash, "code": code, "source": str(collected[code_var])}
	var ids: Array = by_id.keys()
	ids.sort()
	var keep_files := {"index.json": true}
	var index_shaders := {}
	var written := 0
	var rewritten := 0
	for id_var in ids:
		var id := str(id_var)
		var entry: Dictionary = by_id[id]
		var spath := shaders_dir.path_join(id + ".gdshader")
		var mpath := shaders_dir.path_join(id + ".tres")
		keep_files[id + ".gdshader"] = true
		keep_files[id + ".tres"] = true
		var s_rc := _write_text_if_changed_status(spath, str(entry["code"]))
		if s_rc < 0:
			return {"ok": false, "error": "failed writing " + spath, "count": written}
		rewritten += s_rc
		var tres := "[gd_resource type=\"ShaderMaterial\" load_steps=2 format=3]\n\n" \
			+ "[ext_resource type=\"Shader\" path=\"%s\" id=\"1\"]\n\n" % spath \
			+ "[resource]\nshader = ExtResource(\"1\")\n"
		var m_rc := _write_text_if_changed_status(mpath, tres)
		if m_rc < 0:
			return {"ok": false, "error": "failed writing " + mpath, "count": written}
		rewritten += m_rc
		index_shaders[id] = {
			"sha256": str(entry["sha256"]),
			"shader": spath,
			"material": mpath,
			"source": str(entry["source"]),
		}
		written += 1
	var da := DirAccess.open(shaders_dir)
	var pruned := 0
	if da != null:
		for f in da.get_files():
			if keep_files.has(f):
				continue
			if (f.begins_with("s_") and (f.ends_with(".gdshader") or f.ends_with(".tres"))):
				if DirAccess.remove_absolute(ProjectSettings.globalize_path(shaders_dir.path_join(f))) == OK:
					pruned += 1
	var index_payload := {
		"version": SHADER_BANK_VER,
		"count": written,
		"shaders": index_shaders,
	}
	var idx_path := shaders_dir.path_join("index.json")
	var i_rc := _write_text_if_changed_status(idx_path, JSON.stringify(index_payload, "  ") + "\n")
	if i_rc < 0:
		return {"ok": false, "error": "failed writing " + idx_path, "count": written}
	rewritten += i_rc
	return {"ok": true, "count": written, "rewritten": rewritten, "pruned": pruned, "index": idx_path}


func _build_shader_bank() -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var shaders_dir := gen_root.path_join("shaders")
	var res := build_shader_bank(shaders_dir)
	if bool(res.get("ok", false)):
		print("[assets] shader bank: %d shaders in %s (rewritten %d, pruned %d, %.2f s)" % [
			int(res.get("count", 0)), shaders_dir, int(res.get("rewritten", 0)), int(res.get("pruned", 0)), (Time.get_ticks_msec() - t0) / 1000.0])
	else:
		push_warning("[assets] shader bank failed: " + str(res.get("error", "unknown")))
	return res
