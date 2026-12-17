extends Node3D

const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const FACTION_LOOK := preload("res://fx/faction_look.gd")
const SV := preload("res://render/ship_view.gd")   # issue 1434: retire_build collects a terrain load left running
const SKEEP := preload("res://render/shader_keep.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
# The hex board at the game's scale: pointy-top hexes of corner radius 10 (HEX_S), laid out as scene3d.js hexWorld does,
# with the world's z mirrored for Godot. One MultiMesh for the hex fills and one for the outlines (two draws for the
# whole board); overlays (move range, targets, hover, zones) only change instance colours.

const HT := preload("res://render/hull_table.gd")
const BL := preload("res://world/board_look.gd")   # the board look trial (today, A holo, B living, C cinematic + tactical)
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const A4P := preload("res://assets/ships/a4_props.gd")  # A4's painted station and derelicts (null when not built)
const TerrainScorch := preload("res://fx/terrain_scorch.gd")
const BattleLook := preload("res://render/look.gd")
const BV := preload("res://world/blocker_visuals.gd")
const PL := preload("res://world/world_planet.gd")   # issue 1765: the board planet's surfaces
const LS := preload("res://render/line_style.gd")   # issue 1374 (R362): the one line style (width, glow, fade, role colours)
const SHADER_CACHE := preload("res://render/shader_cache.gd")
const HS := 10.0
var HW := HS * sqrt(3.0)
# The one scale table's board-side sizes (issue 710, R247; docs/playbooks/scale.md). All in world units, HEX_S = 10.
# issue 2471 (R490): the sizes live in render/hull_table.gd with the one size law; these names stay for the board's readers
const STATION_BIG_LEN := HT.STATION_BIG_LEN     # a cluster of 5 or more station hexes
const STATION_BIG_HEXES := HT.STATION_BIG_HEXES
static var HULK_SCALE: float = HT.hulk_length()   # a board wreck: the A4 hull scaled to this length (about 11)
const PLANET_R_DEFAULT := 3.0      # the map's planet radius in hexes when it names none
const PLANET_EDGE_K := 1.5         # planetEdge: R * 1.5 * HEX_S + HEX_S / 2

var api = null               # the rules API (godot/rules/battle_api.gd): read through view() and world_info()
var VW := {}                 # the view the board was built from
var WI := {}                 # world_info()
var planet_node: MeshInstance3D = null   # the board planet, when the map has one
var planet_pending := false              # issue 1765: its maps are still loading or baking
var planet_t0 := 0                       # issue 1765: when they started (one load deadline shared with the world)
var planet_ready_ms := -1                # when its maps arrived, from planet_t0 (-1: not yet)
var sun_dir := Vector3(0.4, 0.6, 0.7)   # toward the battle's key light (battle.gd sets it before build)
# the board planet's look per battle, picked by the battle seed: 0 rock, 1 terran, 3 ice, 4 lava, 5 barren. Every colour
# lives in world_planet.gd BOARD_LOOKS, the one planet palette (issue 1765; the old map shader's copies are gone).
const PLANET_LOOKS := [0, 1, 3, 4, 5]
var ox := 0.0
var oz := 0.0
var cells: Array = []        # [{q, r}]
var index := {}              # "q,r" -> instance index
var fills: MultiMeshInstance3D
var rings: MultiMeshInstance3D
var cut_overlay_alpha := 1.0
var base_fill := {}          # "q,r" -> Color (terrain zone tints)
var overlay := {}            # "q,r" -> Color
var ring_over := {}          # "q,r" -> Color
var style_over := {}         # "q,r" -> 1 move hex, 2 hovered or planned move hex (F1: drawn with a lit edge, never a terrain look)
var danger_over := {}        # "q,r" -> 1, 2 or 3: how many enemies can reach the hex next turn (#271 hatching; 3 means 3 or more)
var hover_key := ""
var blocker_visuals: Node3D
var blocker_highlights: Node3D
var props: Node3D
var _station_pending: Array[Node3D] = []
var _station_warm := STAGE_IN.new()
var rock_meshes: Array = []
var wrecks := {}             # issue 1236: unit id -> "q,r" of each wreck the rules laid down during this battle
var wreck_hulls := {}        # issue 1236: unit id -> true where the board laid the burnt hulk (the death left no pieces)
var _warm_hulks: Dictionary[String, Node3D] = {}  # one drawn, unplaced fallback per eligible hull code
var stage_hulk_stock := false
const STAGE_HULK_LIMIT := 12
var _hulk_stock := {}   # Asset fingerprint -> imported scene, immutable burnt materials and first-draw status.
var built := 0               # how many times build() ran (a late wreck check knows its battle is gone)
var props_world := false     # G4 world draws the rocks, debris and nebula; the board keeps hulks, stations and the planet
var title_backdrop := false   # issue 1434: set by the battle for the title menu's backdrop (see _planet)

# The board plane passes through the lower half of tall hulls. Depth-test alone
# cannot protect those pixels, so mask opaque ship/terrain surfaces near the board.
const HULL_MASK := """
uniform sampler2D board_depth : hint_depth_texture, filter_nearest, repeat_disable;
void under_hulls(vec2 screen_uv, mat4 inv_projection, mat4 inv_view) {
	float z = texture(board_depth, screen_uv).r;
	if (z <= 0.000001) { return; }
	vec4 p = inv_projection * vec4(screen_uv * 2.0 - 1.0, z, 1.0);
	vec3 world = (inv_view * vec4(p.xyz / p.w, 1.0)).xyz;
	if (world.y > -20.0) { discard; }
}
"""

const FILL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + HULL_MASK + LS.GLSL + """
varying vec4 vcol;
varying vec2 vp;
varying float style;
varying float band;
varying vec2 wpos;
// Ryan (Nov 20, issue 1359 thread, picked "Only with Z"): the reach hatching covered the whole board and read as random
// far-off grid lines. hatch_hidden 1 (the normal view) draws none; Z and the other looks keep it board-wide.
uniform float hatch_hidden = 0.0;
uniform float cut_overlay_alpha = 1.0;
void vertex() { vcol = COLOR; vp = VERTEX.xz; style = INSTANCE_CUSTOM.r; band = INSTANCE_CUSTOM.g; wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz; }
void fragment() {
	under_hulls(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	// soft inner falloff so a lit hex reads as a glow, not a flat plate
	float r = length(vp) / 10.0;
	float k = mix(0.75, 1.0, smoothstep(0.2, 0.95, r));
	vec3 c = vcol.rgb;
	float a = vcol.a * k;
	if (style > 0.5) {
		// F1: a hex the ship can move to. Terrain tints are flat; a reach hex has a lit inner edge and breathes slowly,
		// so it never reads as terrain (style 2: the hovered or planned hex, brighter and steady)
		vec2 q = abs(vp);
		float d = max(q.x, 0.5 * q.x + 0.8660254 * q.y) / 8.53;
		float hot = style > 1.5 ? 1.0 : 0.0;
		// Every board look: a narrow lit edge and barely tinted space, no scanning blue plate. Issue 1374: the edge is the
		// shared line (render/line_style.gd), a core just inside the hex edge and its glow band inward
		float e = (1.0 - d) * 8.53 - 0.12;
		float rim = ls_line2(e, ls_px(e), max(fwidth(e), 0.0001), 1.0);   // width from the true gradient (2464)
		a = mix(0.012, 0.032, hot) + rim * mix(0.24, 0.5, hot);
		c = mix(LS_MOVE_RIM, LS_MOVE_RIM_HOT, hot);
	}
	if (band > 0.5) {
		// #271 reach hatching, in the threat colour (bone, issue 271 step 2: not red, which is the Nemesis alarm, and not
		// lavender or purple, an AI tell on Ryan's list, R174): how many enemies can bring guns on this hex next turn,
		// carried by the pattern as well as the colour (ui_spec.md 5.2): sparse lines for 1, closer for 2, crossed for 3+.
		// Drawn in board space so the lines run on across hexes.
		// line width: about one pixel at any zoom (screen-space), never thicker than a tenth of the gap between lines
		// R148 (calmer, as the mockup): about three lines across a hex for 1, four for 2 and 3+, and light
		float per = band > 1.5 ? 5.7 : 8.5;
		float d1 = abs(fract((wpos.x + wpos.y) / per) - 0.5) * per;
		float w1 = fwidth(wpos.x + wpos.y);
		float hw1 = min(0.55 * w1, 0.1 * per);
		float l = 1.0 - smoothstep(hw1, hw1 + w1, d1);
		if (band > 2.5) {
			float d2 = abs(fract((wpos.x - wpos.y) / per) - 0.5) * per;
			float w2 = fwidth(wpos.x - wpos.y);
			float hw2 = min(0.55 * w2, 0.1 * per);
			l = max(l, 1.0 - smoothstep(hw2, hw2 + w2, d2));
		}
		// alphas are blended in linear light, so a small number already reads clearly on the dark board (0.03 shows
		// about as bright as 0.2 would in screen colour)
		float h = l * (band > 2.5 ? 0.034 : (band > 1.5 ? 0.028 : 0.022));
		h *= 1.0 - hatch_hidden;
		float A = h + a * (1.0 - h);
		c = (LS_THREAT * h + c * a * (1.0 - h)) / max(A, 0.0001);
		a = A;
	}
	ALBEDO = c;
	ALPHA = clamp(a, 0.0, 1.0) * cut_overlay_alpha;
}
"""
const RING_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// F1: the plain grid (style 0) fades with distance from the ship that is up, so the board is quiet away from the action
// board look trial: mode 0 today, 1 holo (corner ticks and faint edges near the ship that is up and the cursor, nothing
// far away), 2 ghost (only round the cursor), 3 tactical (the whole grid, even)
uniform int mode = 0;
uniform vec3 focus = vec3(0.0);
uniform vec3 cursor = vec3(100000.0);
uniform float cut_overlay_alpha = 1.0;
uniform float near_r = 70.0;
uniform float far_r = 190.0;
// the gravity well: xyz its centre, w how deep the holo grid dips toward it (0: flat)
uniform vec4 well = vec4(0.0);
""" + HULL_MASK + LS.GLSL + """
varying vec4 vcol;
varying float style;
varying float shape;
varying vec3 wp;
varying vec2 vuv;
varying vec2 vpos;
void vertex() {
	vcol = COLOR;
	style = INSTANCE_CUSTOM.r;
	shape = INSTANCE_CUSTOM.g;
	vuv = UV;
	if (UV.y > 0.5) {
		vec3 wv = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float dist = length((VIEW_MATRIX * vec4(wv, 1.0)).xyz);
		// Issue 3317 Option B: Vulkan Forward+ PROJECTION_MATRIX[1][1] is negative; abs() keeps the quad inward
		float px_v = 2.0 * dist / (max(abs(PROJECTION_MATRIX[1][1]), 0.0001) * VIEWPORT_SIZE.y);
		float room = clamp(max(ls_core_w(px_v), LS_CORE_PX * px_v) * 3.5 + 0.6, 1.4, 5.5);
		vec2 dir = normalize(VERTEX.xz);
		VERTEX.xz -= dir * (room * 1.1547 - LS_CORE_W);
	}
	vpos = VERTEX.xz;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (well.w > 0.0 && style < 0.5) {
		float dw = distance(wp.xz, well.xz);
		float f = 1.0 - smoothstep(10.0, 105.0, dw);
		float dy = -well.w * f * f;
		VERTEX.y += dy;
		wp.y += dy;
	}
}
void fragment() {
	vec2 q = abs(vpos);
	float d = 8.660254 - max(q.x, 0.5 * q.x + 0.8660254 * q.y);
	float px = ls_px(d);
	float k = 1.0;
	if (style < 0.5) {
		if (mode == 0) {
			k = 1.0 - smoothstep(near_r, far_r, distance(wp.xz, focus.xz));
		} else if (mode == 1) {
			// Look C lights the action cleanly with a tighter 10.1 pool and crisp continuous edges.
			float kf = 1.0 - smoothstep(26.0, 86.0, distance(wp.xz, focus.xz));
			float kc = 1.0 - smoothstep(14.0, 46.0, distance(wp.xz, cursor.xz));
			float e = min(vuv.x, 1.0 - vuv.x);
			float tick = 1.0 - smoothstep(0.07, 0.2, e);
			k = max(kf, 0.95 * kc) * mix(0.72, 1.0, tick);
		} else if (mode == 2) {
			k = (1.0 - smoothstep(9.0, 30.0, distance(wp.xz, cursor.xz))) * 0.9;
		}
		if (k <= 0.0) { discard; }
	}
	under_hulls(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	float w = ls_core_w(px);
	float thin = ls_dim(w);
	float aa = LS_AA_K * px;
	float cov = 0.0;
	if (style < 0.5) {
		if (mode != 3) {
			w = ls_grid_w(px);
			thin = ls_grid_dim(w);
		}
		float hw = 0.5 * w;
		cov = 1.0 - smoothstep(max(hw - 0.5 * aa, 0.0), hw + 0.5 * aa, d);
	} else {
		// issue 1454 CB-1: in colorblind mode each overlay role also has its own line shape (ring_state's "shape"), so a
		// target never depends on red against ember. 1 corner brackets (target), 2 dashes (in reach from the plan),
		// 3 double line (the hovered hex), 4 heavy dots (danger: your ship in a blast or the ram's victim)
		float lw = w;
		if (shape > 0.5 && shape < 1.5) { lw = w * 2.2; }
		else if (shape > 3.5) { lw = w * 1.8; }
		cov = smoothstep(0.0, aa, d) * (1.0 - smoothstep(lw, lw + aa, d));
		if (shape > 0.5) {
			float t = vuv.x;
			float fa = max(fwidth(t), 0.0001);
			if (shape < 1.5) {
				cov *= 1.0 - smoothstep(0.26 - fa, 0.26 + fa, min(t, 1.0 - t));
			} else if (shape < 2.5) {
				float f = fract(t * 4.0 + 0.125);
				cov *= 1.0 - smoothstep(0.55 - 4.0 * fa, 0.55 + 4.0 * fa, f);
			} else if (shape < 3.5) {
				float c2 = smoothstep(w * 2.3, w * 2.3 + aa, d) * (1.0 - smoothstep(w * 3.2, w * 3.2 + aa, d));
				cov = max(cov, c2);
			} else {
				float f = fract(t * 6.0);
				cov *= 1.0 - smoothstep(0.4 - 6.0 * fa, 0.4 + 6.0 * fa, f);
			}
		}
	}
	if (cov <= 0.001) { discard; }
	ALBEDO = vcol.rgb * vcol.a * k * thin * cov * cut_overlay_alpha;
	ALPHA = 1.0; // Draw after opaque hulls, with depth testing, just like the fill.
}
"""
const OUTLINE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + HULL_MASK + """
uniform float cut_overlay_alpha = 1.0;
varying vec4 vcol;
void vertex() { vcol = COLOR; }
void fragment() {
	under_hulls(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	ALBEDO = vcol.rgb * vcol.a * cut_overlay_alpha;
	ALPHA = 1.0;
}
"""
# board look trial: the edge round each patch of terrain (nebula, storm, debris, rock, zones, the well's rim and pull);
# issue 1374: the shared line shader (render/line_style.gd), its slow shimmer on (LS.material(true))
const EDGE_SHADER := LS.SHADER


func hex_world(q: float, r: float, y := 0.0) -> Vector3:
	return Vector3(HW * (q + r / 2.0) + ox, y, 1.5 * HS * r + oz)


func world_hex(p: Vector3) -> Vector2i:
	var x := p.x - ox
	var z := p.z - oz
	var rr := z / (1.5 * HS)
	var qq := x / HW - rr / 2.0
	# cube rounding
	var cx := qq
	var cz := rr
	var cy := -cx - cz
	var rx := roundf(cx)
	var ry := roundf(cy)
	var rz := roundf(cz)
	var dx := absf(rx - cx)
	var dy := absf(ry - cy)
	var dz := absf(rz - cz)
	if dx > dy and dx > dz:
		rx = -ry - rz
	elif dy > dz:
		ry = -rx - rz
	else:
		rz = -rx - ry
	return Vector2i(int(rx), int(rz))


func key(q, r) -> String:
	return str(int(q)) + "," + str(int(r))


# issue 1434 (LOAD13: start to board 0.9 to 1.4 s in one frame): the battle load passes slice, so each step below gets
# its own frame; build_us names each step's main-thread time for the load bench
var build_us := {}


func build(rules, slice := false, saved_wrecks := {}) -> void:
	build_us = {}
	var t := Time.get_ticks_usec()
	api = rules
	VW = api.view()
	wrecks.clear()
	wreck_hulls.clear()
	_warm_hulks.clear()
	built += 1
	planet_pending = false   # issue 1765: a rebuild never inherits the last build's planet wait
	WI = api.world_info() if api.has_method("world_info") else {}
	for c in get_children():
		c.queue_free()
	cells = []
	for h in VW.get("hexes", []):
		cells.append({"q": int(h["q"]) if h is Dictionary else int(h.q), "r": int(h["r"]) if h is Dictionary else int(h.r)})
	# centre the board on the world origin (the game offsets by G.ox, G.oz the same way)
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for h in cells:
		var p := Vector2(HW * (float(h.q) + float(h.r) / 2.0), 1.5 * HS * float(h.r))
		lo = lo.min(p)
		hi = hi.max(p)
	ox = -(lo.x + hi.x) * 0.5
	oz = -(lo.y + hi.y) * 0.5
	index.clear()
	for i in cells.size():
		index[key(cells[i].q, cells[i].r)] = i
	t = _step("cells", t)
	fills = _mm(_hex_mesh(HS * 0.985, false), FILL_SHADER)
	rings = _mm(_hex_mesh(HS, true), RING_SHADER)
	outline = MeshInstance3D.new()
	outline.name = "ReachOutline"
	var om := ShaderMaterial.new()
	om.shader = SHADER_CACHE.for_code(OUTLINE_SHADER)
	om.set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
	outline.material_override = om
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(outline)
	outline_key = ""
	props = Node3D.new()
	props.name = "Terrain"
	add_child(props)
	t = _step("grid", t)
	var wreck_cells := {}
	for feet in saved_wrecks.values():
		for cell: Vector2i in feet:
			wreck_cells[key(cell.x, cell.y)] = true
	if slice and DisplayServer.get_name() != "headless":
		# issue 1434 (LOAD14: terrain 0.9 s in one frame): the rock, hulk and station files load on worker threads first.
		# Every request is collected once or handed on (_drop_terrain_loads), also when the board leaves the tree mid-wait
		_drop_terrain_loads(false)
		for p in _terrain_files(wreck_cells, saved_wrecks):
			if _terrain_keep.has(p):
				var kept = _terrain_keep[p]
				_terrain_keep.erase(p)
				_terrain_keep[p] = kept
				continue   # loaded by an earlier battle this session: load() is a cache hit
			# issue 4051: use_sub_threads loads scene textures in parallel while non-headless
			if ResourceLoader.load_threaded_request(p, "", A4P.cold_load4()) == OK:
				_terrain_loads.append(p)
		t = _step("terrain_request", t)
		# the cover stays up and frames keep drawing while this waits, so the wait is long; only a load that never ends
		# (60 s) goes on without it, logged, and then _terrain() loads that file itself
		var w0 := Time.get_ticks_msec()
		if not A4P.cold_load4() or not _terrain_loads.is_empty():
			while Time.get_ticks_msec() - w0 < TERRAIN_WAIT_MS:
				await get_tree().process_frame
				if _parked():
					return   # _exit_tree handed the loads on
				var busy := false
				for p in _terrain_loads:
					if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
						busy = true
						break
				if not busy:
					break
		# each request classified once (Artoo on PR 1445): a finished or failed one is collected here, an unfinished one
		# is handed on with no second status read in between
		var running := []
		for p in _terrain_loads:
			var st := ResourceLoader.load_threaded_get_status(p)
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				running.append(p)
			else:
				var res = ResourceLoader.load_threaded_get(p)
				if res != null:
					if title_backdrop:
						_terrain_local.append(res)   # title backdrop stays local so station/hulk scenes leave VRAM on exit
					else:
						_terrain_keep.erase(p)
						if _terrain_keep.size() >= TERRAIN_KEEP_LIMIT:
							_terrain_keep.erase(_terrain_keep.keys()[0])
						_terrain_keep[p] = res   # kept for the session (bounded LRU), so load() finds it cached next battle
		_terrain_loads.clear()
		if not running.is_empty():
			printerr("[board] %d terrain file(s) still loading after %d ms; the terrain loads them itself: %s" % [running.size(), TERRAIN_WAIT_MS, ", ".join(running)])
			SV.retire_build(running, [])
		build_us["terrain_wait"] = (Time.get_ticks_msec() - w0) * 1000
		t = Time.get_ticks_usec()
	_terrain(slice and title_backdrop, wreck_cells)
	for id: String in saved_wrecks:
		var feet: Array[Vector2i] = saved_wrecks[id]
		var fac := _unit_faction(id)
		# Use the same id-seeded plates and burnt hulk as a live kill with no main death pieces.
		# The fresh board has no death FX to keep, and its terrain edges are built below.
		for hull in [false, true]:
			for i in feet.size():
				_put_wreck(id if i == 0 else id + ":bow", feet[i].x, feet[i].y, hull, fac)
	while not _station_pending.is_empty():
		var station := _station_pending.front() as Node3D
		var pieces := station.find_children("*", "MeshInstance3D", true, false)
		if station is MeshInstance3D:
			pieces.push_front(station)
		if not await _station_warm.warm_meshes(self, pieces, "title station") or _parked():
			return
		_station_pending.pop_front()
		_put_station(station)
	t = _step("terrain", t)
	if slice:
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build is out of the tree until its free; its build stops
		t = Time.get_ticks_usec()
	blocker_visuals = BV.new()
	props.add_child(blocker_visuals)
	blocker_visuals.build(VW, hex_world)
	_depth_fragments()
	blocker_highlights = Node3D.new()
	blocker_highlights.visible = cut_overlay_alpha >= 1.0
	add_child(blocker_highlights)
	_zones()
	_well_info()
	t = _step("blockers", t)
	if slice:
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build is out of the tree until its free; its build stops
		t = Time.get_ticks_usec()
	_terrain_edges()
	t = _step("edges", t)
	if slice:
		await get_tree().process_frame
		if _parked():
			return   # issue 1519: a battle left mid-build is out of the tree until its free; its build stops
		t = Time.get_ticks_usec()
	apply_look(false)
	_step("look", t)


# issue 1434 (LOAD15: b2 and b2r each waited 1.4 s for the same terrain files): recent battle terrain files kept
# across repeats (bounded LRU; title backdrops keep their own local list). GPU-holding static: static_caches clears it.
const TERRAIN_KEEP_LIMIT := 16
static var _terrain_keep := {}
var _terrain_local: Array = []


static func terrain_keep_count() -> int:
	return _terrain_keep.size()


static func clear_static() -> void:
	_terrain_keep.clear()
var _terrain_loads := []   # threaded requests not collected yet
const TERRAIN_WAIT_MS := 60000


# collect every terrain request once; wait false: one still running goes to ShipView.retire_build, collected over the
# next frames (the same hand-off as the battle's hull loads), so a close or a leave never waits on it
func _drop_terrain_loads(wait := true) -> void:
	var running := []
	for p in _terrain_loads:
		if wait or ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			ResourceLoader.load_threaded_get(p)
		else:
			running.append(p)
	_terrain_loads.clear()
	if not running.is_empty():
		SV.retire_build(running, [])


# Issue 3055: the battle stage keeps this board between battles. Its meshes go in main's slices (battle.gd
# stage_encounter_nodes); this drops what the last build still held, as a leave did. The next build makes the rest.
func _evict_ephemeral_planet() -> void:
	if is_instance_valid(planet_node) and planet_node.has_meta("ephemeral_bake_key"):
		preload("res://world/world_bake.gd").evict_ephemeral(String(planet_node.get_meta("ephemeral_bake_key")))


func reset_encounter() -> void:
	_evict_ephemeral_planet()
	_terrain_local.clear()
	for station in _station_pending:
		if is_instance_valid(station):
			station.free()
	_station_pending.clear()
	_drop_terrain_loads(false)
	wrecks.clear()
	wreck_hulls.clear()
	_warm_hulks.clear()
	planet_pending = false


func _exit_tree() -> void:
	_evict_ephemeral_planet()
	_terrain_local.clear()
	for station in _station_pending:
		station.free()
	_station_pending.clear()
	_drop_terrain_loads(false)


static func _all_hulk_codes() -> Array[String]:
	var out: Array[String] = []
	if A4P.old_path():
		for code in A4P.OLD_HULKS:
			out.append(str(code))
		return out
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			var s := str(code)
			if not out.has(s):
				out.append(s)
	return out


# Issue 4051: exact hulk codes _terrain() will draw when props_world owns rocks and debris, sharing the
# exact RNG roll helpers (_roll_hulk_turn, _roll_wreck_bit) so no unused hulks are fetched and no live hulk misses.
func _predict_terrain_hulk_codes(T: Dictionary, in_hole: Dictionary, wreck_cells: Dictionary, ships: Dictionary, check_exists: bool) -> Array[String]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var facs := _battle_factions()
	var picked: Array[String] = []
	for k in T:
		if in_hole.has(k) or wreck_cells.has(k):
			continue
		if str(T[k]) != "hulk":
			continue
		var code := A4P.pick_hulk(rng.randi(), facs, "")
		var ship_entry = ships.get(code)
		var res_path := str(ship_entry.get("res", "")) if ship_entry is Dictionary else ""
		var has_scene := (not res_path.is_empty() and (not check_exists or ResourceLoader.exists(res_path)))
		var has_fallback := (not has_scene and ResourceLoader.exists("res://gen/hulls/%s.res" % code))
		if not has_scene and not has_fallback:
			# Missing asset falls back to BV.hulk_fallback() whose RNG stream differs; prefetch all eligible hulks.
			return _all_hulk_codes()
		if not picked.has(code):
			picked.append(code)
		_roll_hulk_turn(rng)
		var phase := 0.0
		for i in 2:
			phase = float(_roll_wreck_bit(rng, i, 1.25, 1.8, true, phase)["phase"])
	return picked


# every file _terrain may load for this view: the rock set (only when props_world is false), the hulks' painted hulls and the station
func _terrain_files(wreck_cells := {}, saved_wrecks := {}) -> Array:
	var man = JSON.parse_string(FileAccess.get_file_as_string("res://gen/manifest.json")) if FileAccess.file_exists("res://gen/manifest.json") else null
	if not (man is Dictionary):
		return []
	return _terrain_files_from(man, wreck_cells, saved_wrecks, true)


func _terrain_files_from(man: Dictionary, wreck_cells := {}, saved_wrecks := {}, check_exists := true) -> Array:
	var fast := A4P.cold_load4()
	var out := []
	var T: Dictionary = VW.get("terrain", {})
	var in_hole := {}
	var m0 = VW.get("map", {})
	if m0 is Dictionary and m0.get("holes", []) is Array:
		for h in m0.get("holes", []):
			if h is Dictionary:
				for cell in h.get("cells", []):
					in_hole[key(int(cell[0]), int(cell[1]))] = true
	var kinds := {}
	for k in T:
		if fast and (in_hole.has(k) or wreck_cells.has(k)):
			continue
		kinds[str(T[k])] = true
	# Issue 4051: when props_world is true, world_rocks draws rocks and _rocks() never runs; skip the legacy rock library.
	if (not fast or not props_world) and man.has("rocks"):
		var set_name := "RST"
		var biome = WI.get("biome")
		if biome is Dictionary and HT.ROCK_SET.has(biome.get("rock", "")):
			set_name = HT.ROCK_SET[biome["rock"]]
		for code in man["rocks"]:
			if man["rocks"][code]["set"] == set_name:
				out.append(str(man["rocks"][code]["res"]))
	var ships: Dictionary = man.get("ships", {}) if man.get("ships") is Dictionary else {}
	if kinds.has("hulk"):
		# Issue 4051: match a4_props.gd (HULKS / OLD_HULKS) instead of the legacy 4-hulk list.
		var hulk_codes: Array = A4P.OLD_HULKS
		if fast:
			hulk_codes = _predict_terrain_hulk_codes(T, in_hole, wreck_cells, ships, check_exists) if props_world else _all_hulk_codes()
		for code in hulk_codes:
			if ships.has(code):
				out.append(str(ships[code]["res"]))
	if fast and not saved_wrecks.is_empty():
		var facs := _battle_factions()
		for id_key in saved_wrecks:
			var id := str(id_key)
			var feet = saved_wrecks[id_key]
			if not (feet is Array):
				continue
			var fac := _unit_faction(id)
			for i in feet.size():
				var cell: Vector2i = feet[i]
				var k := key(cell.x, cell.y)
				if not index.is_empty() and not index.has(k):
					continue
				var wid := id if i == 0 else id + ":bow"
				var wrng := RandomNumberGenerator.new()
				wrng.seed = hash("wreck|%s|%s" % [wid, k])
				var code := A4P.pick_hulk(wrng.randi(), facs, fac)
				if ships.has(code):
					out.append(str(ships[code]["res"]))
	# issue 2459 (Neon on PR 2462): the one derelict of each multi-hex hulk hole, the same code blocker_visuals draws
	if m0 is Dictionary and m0.get("holes", []) is Array:
		for h in m0.get("holes", []):
			if h is Dictionary and str(h.get("kind", "")) == "hulk" and (h.get("cells", []) as Array).size() > 1:
				var code := BV.hole_hulk_code(h["cells"], hex_world, WI, _battle_factions())
				if ships.has(code):
					out.append(str(ships[code]["res"]))
	var spots := A4P.station_spots({"terrain": T, "map": VW.get("map", {})})
	if spots != Vector2i.ZERO:
		# the same station files the battle prefetches: T2 for the big cluster, the outpost for small ones and holes (1791)
		out += A4P.station_files(spots.x == 1, spots.y == 1)
	if kinds.has("station") and (not fast or A4P.old_path() or not ResourceLoader.exists(A4P.T2_PATH)):
		if ships.has("O1_37"):
			out.append(str(ships["O1_37"]["res"]))
	var keep := []
	for p in out:
		if (not check_exists or ResourceLoader.exists(p)) and not keep.has(p):
			keep.append(p)
	return keep


func _step(name: String, t0: int) -> int:
	var t1 := Time.get_ticks_usec()
	build_us[name] = int(build_us.get(name, 0)) + t1 - t0
	return t1


func bounds() -> Vector2:
	var m := Vector2.ZERO
	for h in cells:
		var p := hex_world(h.q, h.r)
		m = m.max(Vector2(absf(p.x), absf(p.z)))
	return m + Vector2(HS, HS)


func _mm(mesh: Mesh, code: String) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = cells.size()
	for i in cells.size():
		mm.set_instance_transform(i, Transform3D(Basis(), hex_world(cells[i].q, cells[i].r, -0.4)))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	m.shader = SHADER_CACHE.for_code(code)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


# a pointy-top hexagon in the xz plane: a filled disc, or a thin ring (the outline)
func _hex_mesh(rad: float, ring: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array = []
	for i in 6:
		var an := deg_to_rad(60.0 * i + 30.0)
		pts.append(Vector2(cos(an), sin(an)))
	if ring:
		var w := LS.CORE_W
		for i in 6:
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[(i + 1) % 6]
			var a0 := Vector3(a.x * rad, 0, a.y * rad)
			var b0 := Vector3(b.x * rad, 0, b.y * rad)
			var a1 := Vector3(a.x * (rad - w), 0, a.y * (rad - w))
			var b1 := Vector3(b.x * (rad - w), 0, b.y * (rad - w))
			# UV.x runs 0 to 1 along each edge (the holo grid brightens the corners)
			# UV.y is 1 on the inner edge (the ring shader widens the line from there when it would draw thinner than a pixel)
			for v in [[a0, 0.0, 0.0], [b0, 1.0, 0.0], [b1, 1.0, 1.0], [a0, 0.0, 0.0], [b1, 1.0, 1.0], [a1, 0.0, 1.0]]:
				st.set_uv(Vector2(v[1], v[2]))
				st.add_vertex(v[0])
	else:
		for i in 6:
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[(i + 1) % 6]
			for v in [Vector3.ZERO, Vector3(a.x * rad, 0, a.y * rad), Vector3(b.x * rad, 0, b.y * rad)]:
				st.add_vertex(v)
	return st.commit()


const ZONE_TINT := {"neb": Color(LS.ROLE["edge_neb"], 0.075), "debris": Color(0.83, 0.75, 0.53, 0.065), "storm": Color(1.0, 0.91, 0.4, 0.065)}
const BASE_FILL := Color(0.04, 0.06, 0.09, 0.18)
# F1: a neutral grey grid (was a pale blue that blended with the move hexes); it fades away from the ship that is up
const BASE_RING: Color = LS.ROLE["grid"]
# F1: the hexes a ship can move to are blue, a colour no terrain, zone or marker uses (nebula violet, debris sand, storm
# yellow, exits green, perimeters red, the relay gold, your ships mint, enemies violet, the hovered hex ember)
const REACH_FILL: Color = LS.ROLE["move_fill"]
const REACH_HOT: Color = LS.ROLE["move_hot"]
const REACH_RING: Color = LS.ROLE["move"]
const REACH_EDGE: Color = LS.ROLE["move_edge"]
# the hovered hex's outline: the battle screen's ember (#ff8a3a; issue 271 step 2, lime retired by R191)
const HOVER_RING: Color = LS.ROLE["hover"]
const TARGET_RING: Color = LS.ROLE["target"]
# the threat map (R) and the reach hatching: bone, the sheet's TEXT (#f0eade) as a wash on the board. Red is the Nemesis
# alarm's alone, lavender and purple are on Ryan's AI-tell list (R174), blue is the reach, ember the next action.
const THREAT: Color = LS.ROLE["threat"]


# objective zones (ui3d.js ZONE_INFO): the exit edge green, the transports' exit and the station perimeter red; the relay
# hex for hold gold
const ZONE_C := {"exit": Color(0.49, 1.0, 0.61, 0.16), "texit": Color(0.88, 0.48, 0.44, 0.16), "guard": Color(0.88, 0.48, 0.44, 0.14)}
var zone_of := {}


func _zones() -> void:
	zone_of.clear()
	var zones: Dictionary = VW.get("zones", {}) if VW.get("zones") is Dictionary else {}
	for h in cells:
		var z = zones.get(key(h.q, h.r))
		if z != null and ZONE_C.has(str(z)):
			var k := key(h.q, h.r)
			zone_of[k] = str(z)
			base_fill[k] = ZONE_C[str(z)]
	var o = VW.get("obj")
	if o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary:
		base_fill[key(o["hex"]["q"], o["hex"]["r"])] = Color(0.82, 0.65, 0.29, 0.3)


# Issue 3317 section 3: computed ring colour and shader style (1.0 overlay/hover, 0.0 plain grid) for one hex.
# Move hexes (style_over 1/2) draw one crisp rim in FILL_SHADER, never a second REACH_RING or plain grid seam;
# hovering an in-range enemy keeps its red TARGET_RING instead of overwriting with ember HOVER_RING.
func ring_state(k: String, base_ring := Color(-1, 0, 0, 0)) -> Dictionary:
	var br: Color = base_ring if base_ring.r >= 0.0 else LOOK_RING.get(str(BL.spec()["grid"]), BASE_RING)
	var is_move := float(style_over.get(k, 0)) > 0.5
	var has_over := ring_over.has(k) and not (is_move and (ring_over[k] as Color).is_equal_approx(REACH_RING))
	var rc: Color = ring_over[k] if has_over else (Color(0, 0, 0, 0) if is_move else br)
	var keep_target := has_over and rc.is_equal_approx(TARGET_RING)
	if k == hover_key and not keep_target:
		rc = HOVER_RING   # the hovered hex: the ember, the next action (issue 271; lime retired, R191)
	var shape := 0
	if colorblind and (has_over or k == hover_key):
		shape = cb_shape(rc)
		rc = cb_color(rc)
	return {"color": rc, "style": 1.0 if (has_over or k == hover_key) else 0.0, "shape": shape}


# ---------------------------------------------------------------- issue 1454 CB-1: colorblind mode
# Player setting "colorblind" (Settings, end of the Battle column). Off: the board is exactly as before. On: the ring roles that differ only by
# red against orange (target, in reach from the plan, the hovered hex, danger) each get a line shape (RING_SHADER shape 1 to 4)
# and a colour pair picked to stay apart under protanopia, deuteranopia and tritanopia (render/test/colorblind_1454_check.gd
# measures CIE76 distance on simulated colour vision, the same measure as glass_shell's FRIEND note).
static var colorblind := false
const CB_SHAPE := {"target": 1, "target_plan": 2, "hover": 3, "danger": 4}
const CB_COLOR := {
	"target": Color(0.9, 0.0, 0.3, 0.95),         # crimson, corner brackets: still the target, never close to the hover amber
	"target_plan": Color(1.0, 1.0, 0.9, 0.9),     # near white, dashed: "these guns reach it from the plan"
	"hover": Color(1.0, 0.6, 0.0, 0.9),           # amber, double line: the next action (the ember family)
	"danger": Color(0.9, 0.0, 0.3, 1.0),          # the target crimson, dotted: your own ship would be hit
}


static func cb_role(c: Color) -> String:
	for role in CB_SHAPE:
		if c.is_equal_approx(LS.ROLE[role]):
			return role
	return ""


static func cb_shape(c: Color) -> int:
	return int(CB_SHAPE.get(cb_role(c), 0))


static func cb_color(c: Color) -> Color:
	var role := cb_role(c)
	return CB_COLOR[role] if role != "" else c


# colorblind is one static for every board, so each live board refreshes on its own call (the battle and the title showcase
# can both be up; an early return on "already set" would leave the second one drawn in the old mode)
func set_colorblind(on: bool) -> void:
	colorblind = on
	if rings != null:
		refresh()


func refresh() -> void:
	var fm := fills.multimesh
	var rm := rings.multimesh
	var sp := BL.spec()
	var base_ring: Color = LOOK_RING.get(str(sp["grid"]), BASE_RING)
	for i in cells.size():
		var k := key(cells[i].q, cells[i].r)
		var c: Color
		if overlay.has(k):
			c = overlay[k]
		elif sp["fills"]:
			c = base_fill.get(k, BASE_FILL if sp["plate"] else Color(0, 0, 0, 0))
		else:
			c = Color(0, 0, 0, 0)
		fm.set_instance_color(i, c)
		var stl := float(style_over.get(k, 0))
		fm.set_instance_custom_data(i, Color(stl, float(danger_over.get(k, 0)), 0, 0))
		var rs := ring_state(k, base_ring)
		rm.set_instance_color(i, rs["color"])
		rm.set_instance_custom_data(i, Color(rs["style"], rs["shape"], 0, 0))


# fills and rings per hex ("q,r" -> Color); styles "q,r" -> 1 (a move hex) or 2 (the hovered or planned move hex)
func set_overlay(o: Dictionary, rings_o := {}, styles := {}) -> void:
	overlay = o
	ring_over = rings_o
	style_over = styles
	refresh()


# #271: the reach hatching bands ("q,r" -> 1, 2 or 3); an empty dictionary clears them
func set_danger(d: Dictionary) -> void:
	if d == danger_over:
		return
	danger_over = d
	refresh()


var _hover_raw := ""   # the hex under the cursor even off the board's cells (a set-piece hole), for the 1359 rims


func set_hover(q: int, r: int) -> void:
	_hover_raw = key(q, r)
	_show_hover_edge(_hover_raw)
	var k := key(q, r) if index.has(key(q, r)) else ""
	if k != hover_key:
		hover_key = k
		if rings != null and rings.material_override is ShaderMaterial:
			(rings.material_override as ShaderMaterial).set_shader_parameter("cursor", hex_world(q, r) if k != "" else Vector3(100000, 0, 100000))
		refresh()


# where the plain grid is brightest (the ship that is up, or the camera target)
func set_focus(p: Vector3) -> void:
	if rings != null and rings.material_override is ShaderMaterial:
		(rings.material_override as ShaderMaterial).set_shader_parameter("focus", p)


func set_cut_overlay_alpha(alpha: float) -> void:
	if alpha == cut_overlay_alpha:
		return
	cut_overlay_alpha = alpha
	for mesh in [fills, rings, edges, gas_edges, hazard_edges, solid_edges, cover_edges, _hover_shown, arrival_edge, reach_edge, outline]:
		if is_instance_valid(mesh):
			(mesh.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", alpha)
	if is_instance_valid(blocker_highlights):
		blocker_highlights.visible = alpha >= 1.0


# F1: one bright line around the whole area a ship can reach (keys: "q,r" -> anything), drawn on the board just inside
# the outer hex edges, with a soft glow band; an empty dictionary clears it
var outline: MeshInstance3D
var outline_key := ""


func set_outline(keys: Dictionary, col := REACH_EDGE) -> void:
	# The per-hex soft rims carry the reachable area in every look.
	if outline != null:
		outline.mesh = null


func on_board(q: int, r: int) -> bool:
	return index.has(key(q, r))


# ---------------------------------------------------------------- board look trial (world/board_look.gd)
# Ryan, Nov 1 16:12: "it almost ends up just looking like a board game on top of a cool background with the gray and 2d
# plane aspect". The player look is cine. Z or the Grid button brings up the tactical grid.
# F8 cycles the four looks only in developer mode.

# the plain grid's colour per look (alpha is its strength where it shows)
const LOOK_RING := {"today": BASE_RING, "holo": LS.ROLE["grid_holo"], "ghost": LS.ROLE["grid_ghost"], "tactical": LS.ROLE["grid_tactical"]}
# the terrain edge colours (rgb) and strength (a)
const EDGE_C := {"neb": LS.ROLE["edge_neb"], "storm": LS.ROLE["edge_storm"], "debris": LS.ROLE["edge_debris"],
	"rock": LS.ROLE["edge_rock"], "exit": LS.ROLE["edge_exit"], "texit": LS.ROLE["edge_texit"],
	"guard": LS.ROLE["edge_guard"], "hold": LS.ROLE["edge_hold"], "rim": LS.ROLE["edge_rim"], "pull": LS.ROLE["edge_pull"]}
var edges: MeshInstance3D
var well_c := Vector3.INF      # the gravity well's centre on the board (the dead star), INF when none
var grid_button_enabled := true
var _look_btn: Button = null
var _look_layer: CanvasLayer = null
var _toast: Label = null
var _toast_t := 0.0
var _edge_gain := 0.0
var gas_edges: MeshInstance3D
var _gas_edge_gain := 0.0
# Issue 1267 (Ryan's pick 1, Nov 20): the normal (cine) view keeps its big soft clouds but adds a faint line on the
# outer edge of nebula (cover) and ion storm (shield drain) patches, so where they stop reads without Z
var hazard_edges: MeshInstance3D
var _hazard_edge_gain := 0.0
const HAZARD_EDGE := ["neb", "storm"]
# Issue 1359 (Neon backdrop audit H4; Ryan picked B on Nov 20 11:30 CT, "only show up when you hover over it in
# cinematic mode and then when you have the full grid ... it shows by default"): an amber rim round solid ground (rock,
# hulk, station and the map's set-piece holes; the colour of the planet and station exclusion rims) and a softer tan
# one round debris cover. Z draws every patch (solid_edge, cover_edge); the normal view draws only the patch under the
# cursor (edge_hover, at hover_solid and hover_cover). Z's gas edges leave rock and debris to these two.
const SOLID_EDGE_C: Color = LS.ROLE["edge_solid"]
var solid_edges: MeshInstance3D
var cover_edges: MeshInstance3D
var _solid_edge_gain := 0.0
var _cover_edge_gain := 0.0
var hover_edges: Node3D            # one child mesh per solid or debris patch, named by kind
var _hover_patch := {}             # "q,r" -> that hex's patch mesh under hover_edges
var _edge_hover := false
var _hover_gain := {"solid": 0.0, "cover": 0.0}
var _hover_shown: MeshInstance3D = null


func _well_info() -> void:
	well_c = Vector3.INF
	var meta = VW.get("map")
	if meta is Dictionary and meta.get("deadstar") is Dictionary:
		well_c = hex_world(int(meta["deadstar"]["q"]), int(meta["deadstar"]["r"]))


static func _hdist(q0: int, r0: int, q1: int, r1: int) -> int:
	var dq := q0 - q1
	var dr := r0 - r1
	return int((absi(dq) + absi(dq + dr) + absi(dr)) / 2)


# one mesh with the outer edge of every patch of terrain, objective zone and the well's rim and pull rings: a thin line
# and a soft band fading inward, coloured by kind; how strong it shows is the look's terrain_edge
func _terrain_edges() -> void:
	edges = MeshInstance3D.new()
	edges.name = "TerrainEdges"
	var em := LS.material(true)
	edges.material_override = em
	edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(edges)
	var groups := {}
	var T: Dictionary = VW.get("terrain", {})
	for k in T:
		var t := str(T[k])
		if t == "hulk" or t == "station":
			t = "rock"
		if EDGE_C.has(t) and index.has(k):
			if not groups.has(t):
				groups[t] = {}
			groups[t][k] = true
	for k in zone_of:
		var z := str(zone_of[k])
		if not groups.has(z):
			groups[z] = {}
		groups[z][k] = true
	var o = VW.get("obj")
	if o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary:
		groups["hold"] = {key(o["hex"]["q"], o["hex"]["r"]): true}
	var meta = VW.get("map")
	if well_c != Vector3.INF and meta is Dictionary:
		var wq := int(meta["deadstar"]["q"])
		var wr := int(meta["deadstar"]["r"])
		groups["rim"] = {}
		groups["pull"] = {}
		for h in cells:
			var d := _hdist(h.q, h.r, wq, wr)
			if d <= 3:
				groups["rim"][key(h.q, h.r)] = true
			if d <= 5:
				groups["pull"][key(h.q, h.r)] = true
	# step 2: the natural terrain (nebula, ion storm, debris, rock) gets its own edge mesh, so look C can drop those hex
	# outlines (the gas, wrecks and rocks themselves show where they are) and the tactical grid still brings them back;
	# objective zones and the dead star's rings keep theirs
	gas_edges = MeshInstance3D.new()
	gas_edges.name = "GasEdges"
	gas_edges.material_override = em.duplicate()
	gas_edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gas_edges)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sg := SurfaceTool.new()
	sg.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0
	var ng := 0
	for g in groups:
		if g == "debris" or g == "rock":
			continue   # issue 1359: solid_edges and cover_edges draw these, in Z and on hover
		if g == "neb" or g == "storm":
			ng += _edge_into(sg, groups[g], EDGE_C[g])
		else:
			n += _edge_into(st, groups[g], EDGE_C[g])
	edges.mesh = st.commit() if n > 0 else null
	gas_edges.mesh = sg.commit() if ng > 0 else null
	hazard_edges = MeshInstance3D.new()
	hazard_edges.name = "HazardEdges"
	hazard_edges.material_override = em.duplicate()
	hazard_edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(hazard_edges)
	var sz := SurfaceTool.new()
	sz.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nz := 0
	for g in HAZARD_EDGE:
		if groups.has(g):
			nz += _edge_into(sz, groups[g], EDGE_C[g])
	hazard_edges.mesh = sz.commit() if nz > 0 else null
	# Issue 1359: solid ground includes the map's set-piece holes, which are never board cells
	var solid: Dictionary = (groups.get("rock", {}) as Dictionary).duplicate()
	if meta is Dictionary:
		for hole in meta.get("holes", []):
			if str(hole.get("kind", "")) == "deadstar": continue
			for cell in hole.get("cells", []): solid[key(int(cell[0]), int(cell[1]))] = true
	var cover: Dictionary = groups.get("debris", {})
	solid_edges = _edge_mesh(self, "SolidEdges", em, solid, SOLID_EDGE_C)
	cover_edges = _edge_mesh(self, "CoverEdges", em, cover, EDGE_C["debris"])
	hover_edges = Node3D.new()
	hover_edges.name = "HoverEdges"
	add_child(hover_edges)
	_hover_patch = {}
	_hover_shown = null
	for kind in ["solid", "cover"]:
		var keys: Dictionary = solid if kind == "solid" else cover
		for patch in _patches_of(keys):
			var mi := _edge_mesh(hover_edges, kind, em, patch, SOLID_EDGE_C if kind == "solid" else EDGE_C["debris"])
			mi.visible = false
			for k in patch: _hover_patch[k] = mi


# connected groups of hex keys (six neighbours)
func _patches_of(keys: Dictionary) -> Array:
	var out: Array = []
	var seen := {}
	for k0 in keys:
		if seen.has(k0): continue
		var patch := {}
		var todo: Array = [k0]
		seen[k0] = true
		while not todo.is_empty():
			var k: String = str(todo.pop_back())
			patch[k] = true
			var qr: PackedStringArray = k.split(",")
			for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, -1], [-1, 1]]:
				var nk := key(int(qr[0]) + int(d[0]), int(qr[1]) + int(d[1]))
				if keys.has(nk) and not seen.has(nk):
					seen[nk] = true
					todo.append(nk)
		out.append(patch)
	return out


# issue 1359: the normal view shows the rim of the solid or debris patch under the cursor only
func _show_hover_edge(raw: String) -> void:
	var mi: MeshInstance3D = _hover_patch.get(raw) if _edge_hover else null
	if mi == _hover_shown: return
	if is_instance_valid(_hover_shown): _hover_shown.visible = false
	_hover_shown = mi
	if mi != null:
		(mi.material_override as ShaderMaterial).set_shader_parameter("gain", float(_hover_gain.get(str(mi.get_meta("edge_kind")), 0.0)))
		(mi.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
		mi.visible = fills == null or fills.visible


func _edge_mesh(parent: Node, nm: String, em: ShaderMaterial, keys: Dictionary, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.set_meta("edge_kind", nm)
	mi.material_override = em.duplicate()
	(mi.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	mi.mesh = st.commit() if _edge_into(st, keys, col) > 0 else null
	return mi


# the outer edges of a set of hexes into a SurfaceTool, drawn with the shared line style (render/line_style.gd, issue
# 1374): the line sits just inside the outer hex edge and its glow band runs inward; col is the role's colour and strength
func _edge_into(st: SurfaceTool, keys: Dictionary, col: Color, y := -0.36) -> int:
	var corners: Array = []
	for i in 6:
		var an := deg_to_rad(60.0 * i + 30.0)
		corners.append(Vector3(cos(an), 0, sin(an)))
	var n := 0
	var r0 := HS * 0.97
	for k in keys:
		var qr: PackedStringArray = str(k).split(",")
		var c := hex_world(int(qr[0]), int(qr[1]), y)
		for i in 6:
			var a: Vector3 = corners[i]
			var b: Vector3 = corners[(i + 1) % 6]
			var nb := world_hex(c + (a + b) * 0.5 * HS * 2.0)
			if keys.has(key(nb.x, nb.y)):
				continue
			n += 1
			# toward the centre along the corner spokes, scaled so one unit along them is one unit in from the edge
			LS.strip_into(st, c + a * r0, c + b * r0, -a / 0.8660254, -b / 0.8660254, "edge", col)
	return n


# push the current look into the board's shaders, its colours and the world (gas, debris, the well, the dark floor)
func apply_look(toast := true) -> void:
	if fills == null:
		return
	var sp := BL.spec()
	var g := str(sp["grid"])
	var rm := rings.material_override as ShaderMaterial
	rm.set_shader_parameter("mode", {"today": 0, "holo": 1, "ghost": 2, "tactical": 3}.get(g, 0))
	rm.set_shader_parameter("well", Vector4(well_c.x, well_c.y, well_c.z, 9.0) if (sp["funnel"] and well_c != Vector3.INF) else Vector4.ZERO)
	_edge_gains(sp)
	refresh()
	if is_inside_tree():
		get_tree().call_group("vs_world", "set_look")
	_look_ui(toast)


func _edge_gains(sp: Dictionary) -> void:
	if edges != null:
		_edge_gain = float(sp["terrain_edge"])
		(edges.material_override as ShaderMaterial).set_shader_parameter("gain", _edge_gain)
		edges.visible = _edge_gain > 0.0
	if gas_edges != null:
		_gas_edge_gain = float(sp.get("gas_edge", sp["terrain_edge"]))
		(gas_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _gas_edge_gain)
		gas_edges.visible = _gas_edge_gain > 0.0
	if hazard_edges != null:
		_hazard_edge_gain = float(sp.get("hazard_edge", 0.0))
		(hazard_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _hazard_edge_gain)
		hazard_edges.visible = _hazard_edge_gain > 0.0
	if solid_edges != null:
		_solid_edge_gain = float(sp.get("solid_edge", sp.get("gas_edge", sp["terrain_edge"])))
		(solid_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _solid_edge_gain)
		solid_edges.visible = _solid_edge_gain > 0.0
	if cover_edges != null:
		_cover_edge_gain = float(sp.get("cover_edge", sp.get("gas_edge", sp["terrain_edge"])))
		(cover_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _cover_edge_gain)
		cover_edges.visible = _cover_edge_gain > 0.0
	if fills != null and fills.material_override is ShaderMaterial:
		(fills.material_override as ShaderMaterial).set_shader_parameter("hatch_hidden", 1.0 if bool(sp.get("hatch_hidden", false)) else 0.0)
	_edge_hover = bool(sp.get("edge_hover", false))
	_hover_gain = {"solid": float(sp.get("hover_solid", 0.0)), "cover": float(sp.get("hover_cover", 0.0))}
	if is_instance_valid(_hover_shown): _hover_shown.visible = false
	_hover_shown = null
	_show_hover_edge(_hover_raw)


func _look_ui(toast: bool) -> void:
	if not is_inside_tree():
		return
	if _look_layer == null:
		_look_layer = CanvasLayer.new()
		_look_layer.layer = 5
		add_child(_look_layer)
		_look_btn = Button.new()
		_look_btn.text = "Grid  (Z)"
		_look_btn.toggle_mode = true
		_look_btn.focus_mode = Control.FOCUS_NONE
		_look_btn.tooltip_text = "Show the full tactical grid"
		_look_btn.add_theme_font_size_override("font_size", 18)
		_look_btn.anchor_left = 1.0
		_look_btn.anchor_right = 1.0
		_look_btn.offset_left = -150.0
		_look_btn.offset_right = -18.0
		_look_btn.offset_top = 120.0
		_look_btn.offset_bottom = 160.0
		_look_btn.toggled.connect(func(on: bool) -> void:
			if BL.tactical != on:
				BL.tactical = on
				apply_look(false))
		_look_layer.add_child(_look_btn)
		_toast = Label.new()
		_toast.add_theme_font_size_override("font_size", 26)
		_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_toast.add_theme_constant_override("outline_size", 6)
		_toast.anchor_left = 0.5
		_toast.anchor_right = 0.5
		_toast.offset_left = -400.0
		_toast.offset_right = 400.0
		_toast.offset_top = 90.0
		_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast.visible = false
		_look_layer.add_child(_toast)
	_look_btn.set_pressed_no_signal(BL.tactical)
	_look_btn.visible = grid_button_enabled and BL.current() == "cine"
	if toast:
		_toast.text = "Board look: " + str(BL.NAMES.get(BL.current(), BL.current())) + ("  (F8: next look)" if BL.current() != "cine" else "  (Z: tactical grid, F8: next look)")
		_toast.visible = true
		_toast_t = 3.0


func _process(dt: float) -> void:
	if _toast != null and _toast.visible:
		_toast_t -= dt
		if _toast_t <= 0.0:
			_toast.visible = false
	# the title screen's showcase hides the grid: the edges and the button go with it
	if fills != null:
		if edges != null:
			edges.visible = fills.visible and _edge_gain > 0.0
		if gas_edges != null:
			gas_edges.visible = fills.visible and _gas_edge_gain > 0.0
		if hazard_edges != null:
			hazard_edges.visible = fills.visible and _hazard_edge_gain > 0.0
		if solid_edges != null:
			solid_edges.visible = fills.visible and _solid_edge_gain > 0.0
		if cover_edges != null:
			cover_edges.visible = fills.visible and _cover_edge_gain > 0.0
		if is_instance_valid(_hover_shown):
			_hover_shown.visible = fills.visible
		if _look_layer != null:
			_look_layer.visible = fills.visible


func toggle_tactical_grid() -> void:
	if BL.current() == "cine":
		BL.tactical = not BL.tactical
		apply_look(false)


func _unhandled_input(e: InputEvent) -> void:
	if fills == null or not fills.visible or ModalFocus.any_open():
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k := (e as InputEventKey).keycode
		if k == KEY_F8 and BL.developer_enabled():
			BL.next()
			apply_look(true)
			get_viewport().set_input_as_handled()
		elif k == KEY_Z and BL.current() == "cine":
			toggle_tactical_grid()
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- terrain props

func _rock_lib() -> Array:
	var man = JSON.parse_string(FileAccess.get_file_as_string("res://gen/manifest.json")) if FileAccess.file_exists("res://gen/manifest.json") else null
	var set_name := "RST"
	var biome = WI.get("biome")
	if biome is Dictionary and HT.ROCK_SET.has(biome.get("rock", "")):
		set_name = HT.ROCK_SET[biome["rock"]]
	var out: Array = []
	if man is Dictionary:
		for code in man["rocks"]:
			if man["rocks"][code]["set"] == set_name:
				out.append(load(man["rocks"][code]["res"]))
	return out


func _terrain(warm_station := false, wreck_cells := {}) -> void:
	base_fill.clear()
	rock_meshes = [] if props_world and A4P.cold_load4() else _rock_lib()
	var rng := RandomNumberGenerator.new()
	rng.seed = int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var T: Dictionary = VW.get("terrain", {})
	# Astra on PR 2462: a blocked hole's own renderer (world/blocker_visuals.gd) owns its hexes, so a terrain hulk, rock or
	# debris roll that lands inside a hole draws nothing here (two hulks drew in one hole on a colossus graveyard)
	var in_hole := {}
	var holes = VW.get("map", {}).get("holes", []) if VW.get("map") is Dictionary else []
	for h in (holes if holes is Array else []):
		if h is Dictionary:
			for cell in h.get("cells", []):
				in_hole[key(int(cell[0]), int(cell[1]))] = true
	for k in T:
		var typ: String = T[k]
		var qr: PackedStringArray = k.split(",")
		var q := int(qr[0])
		var r := int(qr[1])
		var c := hex_world(q, r)
		if ZONE_TINT.has(typ):
			base_fill[k] = ZONE_TINT[typ]
		if in_hole.has(k) or wreck_cells.has(k):
			continue
		match typ:
			"rock":
				if not props_world:
					_rocks(c, rng, 3 + rng.randi() % 3, 2.5, 6.5)
			"hulk":
				var faction := _hulk(c, rng)
				_hulk_bits(c, rng, faction)
			"debris":
				if not props_world:
					_wreck_bits(c, rng, 5, 0.5, 1.4)
			"station":
				pass
	_planet()
	_beacon()
	_relay_label()
	# one station structure per cluster of station hexes (the game builds one across the cluster)
	var seen := {}
	for k in T:
		if T[k] != "station" or seen.has(k) or in_hole.has(k):
			continue
		var stack := [k]
		var cl: Array = []
		seen[k] = true
		while not stack.is_empty():
			var cur: String = stack.pop_back()
			cl.append(cur)
			var qr: PackedStringArray = cur.split(",")
			for d in [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]:
				var nk := key(int(qr[0]) + d[0], int(qr[1]) + d[1])
				if T.get(nk, "") == "station" and not seen.has(nk) and not in_hole.has(nk):
					seen[nk] = true
					stack.append(nk)
		var cen := Vector3.ZERO
		var centres: Array[Vector3] = []
		for ck in cl:
			var qr2: PackedStringArray = ck.split(",")
			var p := hex_world(int(qr2[0]), int(qr2[1]))
			centres.append(p)
			cen += p
		cen /= float(cl.size())
		var clearance := HS
		for p in centres:
			clearance = maxf(clearance, cen.distance_to(p) + HS)
		var size := HT.station_length(cl.size())
		var teaching: bool = cl.size() == 3 and VW.get("map", {}).get("stationR", 0) == 1
		var rel: Array = []
		for p in centres:
			rel.append(Vector2(p.x - cen.x, p.z - cen.z))
		_station(cen, rng, size, teaching, clearance, rel, warm_station)


# Issue 1582 item 4: a few small loose fragments hang below the plane round each rock and debris hex, so a field has
# depth. They sit well below the battle plane where warships now rest (issue 4025, render/altitude_band.gd) and far
# below the wings' passes. They stay near the hex centre because a point under the plane draws a little toward the
# camera (Fable on PR 1874, item 3). Only the rock at the hex centre blocks. Fragments use their own seed so the
# board's other random draws do not shift. A look only.
const FRAG_Y := [4.6, 6.5]     # depth under the plane (world units)
const FRAG_S := [0.45, 1.25]   # fragment size
const FRAG_R := [1.2, 3.5]     # distance from the hex middle
var depth_frags: Node3D


func _depth_fragments() -> void:
	if depth_frags != null and is_instance_valid(depth_frags):
		depth_frags.queue_free()
	depth_frags = Node3D.new()
	depth_frags.name = "fx_depth_fragments"
	add_child(depth_frags)
	var T: Dictionary = VW.get("terrain", {}) if VW.get("terrain") is Dictionary else {}
	var biome = WI.get("biome")
	var rock_kind := str(biome.get("rock", "stone")) if biome is Dictionary else "stone"
	var names: Array = BV.WR.names_for(rock_kind)
	if names.is_empty():
		return
	# the same procedural rocks and finish the world's blockers use (world/blocker_visuals.gd), so the chips match
	var mat: ShaderMaterial = BV.WR.material(rock_kind, {"haze_max": 0.0})
	mat.set_shader_parameter("lift", 1.2)
	mat.set_shader_parameter("amb", 0.65)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("depth|%s" % str(WI.get("seed", 1)))
	var keys: Array = T.keys()
	keys.sort()
	for k in keys:
		var typ: String = T[k]
		if typ != "rock" and typ != "debris":
			continue
		var qr: PackedStringArray = str(k).split(",")
		var c := hex_world(int(qr[0]), int(qr[1]))
		for i in (3 if typ == "rock" else 2):
			var mesh_name := str(names[rng.randi() % names.size()])
			var a := rng.randf() * TAU
			var rad := rng.randf_range(FRAG_R[0], FRAG_R[1])
			var y := -rng.randf_range(FRAG_Y[0], FRAG_Y[1])
			var mi := BV.cluster_piece(depth_frags, BV.WR.mesh(mesh_name), mat, c + Vector3(cos(a) * rad, y, sin(a) * rad), rng.randf_range(FRAG_S[0], FRAG_S[1]), rng)
			mi.name = "frag_" + mesh_name
			var box := (mi.mesh as Mesh).get_aabb()
			mi.set_instance_shader_parameter("rock_radius", box.position.abs().max(box.end.abs()).length())
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _rocks(c: Vector3, rng: RandomNumberGenerator, n: int, s0: float, s1: float) -> void:
	if rock_meshes.is_empty():
		var mi := MeshInstance3D.new()
		mi.mesh = BV.WR.fallback_mesh("board_rock")
		mi.scale = Vector3.ONE * minf(s1, 7.5)
		mi.position = c + Vector3.UP
		props.add_child(mi)
		return
	for i in n:
		var mi := MeshInstance3D.new()
		mi.mesh = rock_meshes[rng.randi() % rock_meshes.size()]
		var s := rng.randf_range(s0, s1)
		var off := Vector3(rng.randf_range(-5.5, 5.5), rng.randf_range(-2.5, 2.5), rng.randf_range(-5.5, 5.5))
		mi.transform = Transform3D(Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)).scaled(Vector3.ONE * s), c + off)
		props.add_child(mi)


func _hulk_bits(c: Vector3, rng: RandomNumberGenerator, faction: String) -> void:
	_wreck_bits(c, rng, 2, 1.25, 1.8, faction, true)


static func _roll_wreck_bit(rng: RandomNumberGenerator, i: int, s0: float, s1: float, around_hulk: bool, phase: float) -> Dictionary:
	var pick := rng.randi()
	var s := rng.randf_range(s0, s1)
	var off: Vector3
	if around_hulk:
		# Opposite flanks, below the raised hull. Keep the whole scrap inside the hex.
		phase += rng.randf() * TAU if i == 0 else PI + rng.randf_range(-0.55, 0.55)
		var radius := HT.hulk_fit_radius() - s - rng.randf_range(0.0, 0.45)
		off = Vector3(cos(phase) * radius, rng.randf_range(-1.6, 0.4), sin(phase) * radius)
	else:
		off = Vector3(rng.randf_range(-5.5, 5.5), rng.randf_range(-2.5, 2.5), rng.randf_range(-5.5, 5.5))
		# The square scatter can overshoot the hex at its corners. Reserve the
		# same unit mesh radius as the hulk flank without changing random draws.
		var horizontal := Vector2(off.x, off.z).limit_length(HT.hulk_fit_radius() - s)
		off.x = horizontal.x
		off.z = horizontal.y
	var euler := Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
	return {"pick": pick, "s": s, "off": off, "euler": euler, "phase": phase}


static func _roll_hulk_turn(rng: RandomNumberGenerator) -> Basis:
	return Basis.from_euler(Vector3(rng.randf_range(-0.5, 0.5), rng.randf() * TAU, rng.randf_range(-0.6, 0.6)))


# Issue 2459 (RC6) + 1362: loose pieces round a hulk hex and on a debris hex draw faction-matched ship-kit scraps
# via the shared resolver (BV.LIVING.resolve_debris_factions) so populated and empty/unknown rosters use the same
# authored scraps as world_living.gd and blocker_visuals.gd, with the same random draws as _rocks.
func _wreck_bits(c: Vector3, rng: RandomNumberGenerator, n: int, s0: float, s1: float, own := "", around_hulk := false) -> void:
	var raw_facs: Variant = [own] if not own.is_empty() and BV.LIVING.is_valid_scrap_faction(own) else _battle_factions()
	var facs := BV.LIVING.resolve_debris_factions(raw_facs)
	var faction_entries: Array = BV.LIVING.faction_wreck_entries(facs)
	var pieces: Array = BV.LIVING.wreck_pieces() if faction_entries.is_empty() else []
	var phase := 0.0
	for i in n:
		var mi := MeshInstance3D.new()
		var roll := _roll_wreck_bit(rng, i, s0, s1, around_hulk, phase)
		var pick: int = int(roll["pick"])
		phase = float(roll["phase"])
		if not faction_entries.is_empty():
			var entry: Dictionary = faction_entries[pick % faction_entries.size()]
			mi.mesh = entry["mesh"] as Mesh
			mi.material_override = null
			mi.set_meta("wreck_faction", String(entry["faction"]))
		else:
			mi.mesh = pieces[pick % pieces.size()]
			mi.material_override = BV.wreck_material()
		mi.set_meta("wreck_bit", true)
		var s: float = float(roll["s"])
		var off: Vector3 = roll["off"]
		var euler: Vector3 = roll["euler"]
		mi.transform = Transform3D(Basis.from_euler(euler).scaled(Vector3.ONE * s), c + off)
		props.add_child(mi)


func _hulk(c: Vector3, rng: RandomNumberGenerator, own := "") -> String:
	# issue 1767 (R419): all six factions' derelicts, mostly the factions in this battle, so a Chorus or Glasswright
	# graveyard shows their own dead. One draw, as before, so the rest of the board's props do not shift.
	var code := A4P.pick_hulk(rng.randi(), _battle_factions(), own)
	var node: Node3D = _warm_hulks.get(code)
	_warm_hulks.erase(code)
	var warmed := is_instance_valid(node)
	if not warmed:
		node = _make_hulk(code, own)
	var faction := own if not own.is_empty() else A4P.hulk_faction(code)
	if node == null:
		BV.hulk_fallback(props, c, rng, faction)
		return faction
	# Same rotation draws and scale as the cold path. Move the parked hulk before making it visible.
	var turn := _roll_hulk_turn(rng)
	node.transform = Transform3D(turn.scaled(_hulk_scale(node)), c)
	if node.get_parent() == null:
		props.add_child(node)
	BV.fit_hulk(node, c)
	if warmed:
		node.show()
	return str(node.get_meta("hulk_faction", node.get_meta("wreck_fallback_faction", faction)))


func _make_hulk(code: String, faction := "") -> Node3D:
	var a4 := A4P.hulk(code)
	if a4 != null:
		return a4
	var p := "res://gen/hulls/%s.res" % code
	if not ResourceLoader.exists(p):
		return null
	if faction.is_empty(): faction = A4P.hulk_faction(code)
	return _fallback_hulk(load(p) as Mesh, faction)


static func _fallback_hulk(mesh: Mesh, faction: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	# Old painted hulls already have a finish. Only an unpainted surface
	# needs the picked wreck faction's deliberate fallback.
	if faction.is_empty(): faction = FACTION_LOOK.FALLBACK
	for i in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(i) as BaseMaterial3D
		var m := src.duplicate() as BaseMaterial3D if src != null else StandardMaterial3D.new()
		if src == null:
			m.albedo_color = FRAGMENTS.fallback_paint(faction)
			m.roughness = 0.85
			m.metallic = 0.3
		m.emission_enabled = false
		mi.set_surface_override_material(i, m)
	mi.set_meta("wreck_fallback_faction", faction)
	return mi


func _hulk_scale(node: Node3D) -> Vector3:
	return Vector3.ONE * HULK_SCALE if node.has_meta("hulk_faction") else Vector3(HULK_SCALE, HULK_SCALE, -HULK_SCALE)


func _wreck_hulk_codes() -> Array:
	if A4P.old_path():
		return A4P.OLD_HULKS
	var codes := []
	for fac in _battle_factions():
		codes.append_array(A4P.HULKS.get(fac, []))
	return codes


# Issue 2319: a split with no cut pieces lays this burnt board hulk on the following process frame.
# Build its real paint (including the source texture readback) and draw its real mesh and material passes under
# the cover. Keep that hulk parked on the board and reuse it without a load, repaint or reparent on the kill frame.
func warm_wreck_hulks(cam: Camera3D, keep_going: Callable) -> void:
	var build_id := built
	var headless := DisplayServer.get_name() == "headless"
	for code: String in _wreck_hulk_codes():
		if _warm_hulks.has(code):
			continue
		var stock: Dictionary = {}
		var key := SV.hull_asset_key(code) if stage_hulk_stock else ""
		if not key.is_empty():
			if _hulk_stock.has(key):
				stock = _hulk_stock[key]
				_hulk_stock.erase(key)
			else:
				stock = A4P.hulk_stock(code)
			if not stock.is_empty():
				if _hulk_stock.size() >= STAGE_HULK_LIMIT:
					_hulk_stock.erase(_hulk_stock.keys()[0])
				_hulk_stock[key] = stock
		var node := _make_hulk(code) if stock.is_empty() else A4P.hulk(code, stock)
		if node == null:
			continue
		_warm_hulks[code] = node
		if stock.get("drawn", false):
			node.hide()
			props.add_child(node)
			continue
		var at := cam.global_transform * Vector3(0, 0, -30)
		node.transform = Transform3D(Basis.from_scale(_hulk_scale(node)), props.to_local(at))
		props.add_child(node)
		BV.fit_hulk(node, at - Vector3.UP * 2.0)
		for i in 2:
			if headless:
				await get_tree().process_frame
			else:
				await RenderingServer.frame_post_draw
			if _parked() or build_id != built or not keep_going.call():
				if is_instance_valid(node):
					node.hide()
				return
		node.hide()
		if not stock.is_empty():
			stock["drawn"] = true


# the faction of unit `id` ("" when the view has no such unit), so a ship that dies leaves its own faction's hulk
func _unit_faction(id: String) -> String:
	var base_id := id.trim_suffix(":bow")
	for u in VW.get("units", []):
		if u is Dictionary and str(u.get("id", "")) == base_id and u.get("fac") != null:
			return str(u["fac"])
	return ""


# the factions with ships in this battle (both sides), for the hulk draw
func _battle_factions() -> Array:
	var out: Array = []
	for u in VW.get("units", []):
		if u is Dictionary and u.get("fac") != null and not out.has(str(u["fac"])):
			out.append(str(u["fac"]))
	return out


# the biome's station kind (rules REGION_BIOME: rig, ring or spire), "" when the battle rolled none
func station_kind() -> String:
	var biome = WI.get("biome")
	return str(biome.get("station", "")) if biome is Dictionary else ""


func _station(c: Vector3, rng: RandomNumberGenerator, size := STATION_BIG_LEN, teaching := false, clearance := 0.0, cells: Array = [], warm := false) -> void:
	# The painted station for this cluster size, with the original hull below as a fallback. issue 1767: station_T2 on
	# every cluster, fitted inside the cluster's own hexes at its bearing (A4P.fit_scale), level and lifted in proportion.
	# The bearing is drawn first (A4P draws nothing, so the board's random stream is as before).
	var bearing := rng.randf() * 6.0
	var a4 := A4P.station(size, clearance, station_kind(), true, cells, HS, bearing)
	if a4 != null:
		var t2 := a4.has_meta("station_T2")
		bearing = float(a4.get_meta("station_bearing", bearing))   # a fitted T2's best turn (A4P.best_bearing)
		var attitude := Vector3(0, bearing, 0) if t2 else Vector3(0.06, bearing, 0.04)
		var k: float = a4.scale.x
		var offset := Vector3(0, 3, 0) * k
		if bool(a4.get_meta("station_outpost", false)):
			offset.y = A4P.lift_outpost(a4)
		if teaching and not t2:
			# Bank O1_37 into the triangular cluster at full scale and lift its low edge above the grid.
			attitude = Vector3(deg_to_rad(-63.0), deg_to_rad(65.0), 0.0)
			offset = Vector3(2.0, 13.0, 1.5)
		a4.transform = Transform3D(Basis.from_euler(attitude).scaled(Vector3.ONE * k), c + offset)
		_stage_station(a4, warm)
		return
	var p := "res://gen/hulls/O1_37.res"
	if not ResourceLoader.exists(p):
		return
	# the game's station (ships3d.js buildMeshStation): one structure across the station hexes, 46 long, lifted 3
	var mi := MeshInstance3D.new()
	mi.mesh = load(p)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.36, 0.38, 0.42)
	m.metallic = 0.55
	m.roughness = 0.5
	var src = (mi.mesh as Mesh).surface_get_material(0)
	if src is StandardMaterial3D:
		m.normal_enabled = (src as StandardMaterial3D).normal_enabled
		m.normal_texture = (src as StandardMaterial3D).normal_texture
		m.ao_enabled = (src as StandardMaterial3D).ao_enabled
		m.ao_texture = (src as StandardMaterial3D).ao_texture
		m.ao_texture_channel = (src as StandardMaterial3D).ao_texture_channel
	BattleLook.ao_floor(m)   # issue 3020 r3: the old O1_37's AO map bakes 0 in its pockets
	mi.material_override = m
	mi.transform = Transform3D(Basis.from_euler(Vector3(0.06, bearing, 0.04)).scaled(Vector3(size, size, -size)), c + Vector3(0, 3, 0))
	_stage_station(mi, warm)



func _stage_station(station: Node3D, warm: bool) -> void:
	if warm:
		_station_pending.append(station)
	else:
		_put_station(station)


func _put_station(station: Node3D) -> void:
	props.add_child(station)
	station.set_meta("board_station", true)
	if station.has_meta("station_T2") and BattleLook.post_fx_enabled("DECALS"):
		TerrainScorch.station(station)


func station_at(point: Vector3) -> Node3D:
	var nearest: Node3D
	var best := INF
	for node in props.get_children():
		if not node.has_meta("board_station"): continue
		var candidate := node as Node3D
		var distance := Vector2(point.x, point.z).distance_squared_to(
			Vector2(candidate.global_position.x, candidate.global_position.z))
		if distance < best:
			nearest = candidate
			best = distance
	return nearest


# Issue 1536 (Ryan, Nov 22 2026, "Yes"): in a Hold battle the Navy relay beacon O3_11 stands under the hold hex, so the gold hex
# reads as the relay the fleets fight over. Picture only: the rules place nothing there and ships still end their moves on
# the hex above it. It sits below the board plane (its top under the grid), so a ship holding the hex floats over it, and its
# lens is turned toward the player's side of the board and tipped up, so the blue rings read from the battle camera.
const BEACON_SRC_LEN := HT.BEACON_SRC_LEN   # O3's length_world
static var BEACON_LEN: float = HT.beacon_length()   # through the one size law (below its knee; issue 2471)
const BEACON_TOP := -0.6      # the highest point of the beacon, just under the grid
const BEACON_TILT := 35.0     # degrees the lens is tipped up from level
# Ryan's 1536B look (Nov 22, "Lift it onto the hex"): under the grid, the beacon slid to the near edge of its hex from the
# battle camera. Its middle now sits on the sightline from the camera's opening (home) eye through the hex centre, so the
# player sees it centred in the gold hex at the opening view while its top stays under the grid (Artoo on PR 1561: a real
# perspective sightline, not a fixed z shift, so a hold hex off the camera's axis centres too).
const BEACON_VIEW_B := 0.98   # camera_rig home_b: the home view's angle from straight up
var beacon_node: Node3D = null


func _beacon() -> void:
	beacon_node = null
	var o = VW.get("obj")
	if not (o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary):
		return
	var t0 := Time.get_ticks_usec()
	var n := A4P.beacon(BEACON_LEN)
	if n == null:
		return
	print("[board] relay beacon ready in %.1f ms (threaded prefetch collected, issue 1536)" % ((Time.get_ticks_usec() - t0) / 1000.0))
	# lens (+x) toward +z (the player's side, where the battle camera starts), then tipped up by BEACON_TILT
	var basis := Basis(Vector3.RIGHT, -deg_to_rad(BEACON_TILT)) * Basis(Vector3.UP, -PI / 2.0)
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D(basis, Vector3.ZERO) * _rel_to(mi as Node3D, n)
		var bb: AABB = xf * (mi as MeshInstance3D).get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	var drop := BEACON_TOP - box.end.y              # the top just under the grid
	var depth := -(box.get_center().y + drop)       # how far the beacon's middle sits under the grid
	var h := hex_world(float(o["hex"]["q"]), float(o["hex"]["r"]), 0.0)
	var eye := home_eye(VW.get("units", []))
	var mid := h + (h - eye) * (depth / maxf(eye.y, 1.0))   # on the sightline from the eye through h, depth under the grid
	n.transform = Transform3D(basis, mid - box.get_center())
	props.add_child(n)
	beacon_node = n


# Council item 23 (issue 1403): "I cannot find the relay". The hold hex carries a gold RELAY name on the board, drawn over
# the ships and the beacon at a fixed size on screen (readable zoomed out), at the hex's far edge so a ship holding the hex
# does not cover it. Built with or without the O3_11 beacon. Picture only; the rules place nothing there.
const RELAY_LABEL_TEXT := "RELAY"
const RELAY_LABEL_COL := Color(1.0, 0.78, 0.35)   # line_style edge_hold, the relay hex's own outline gold
var relay_label: Label3D = null


func _relay_label() -> void:
	relay_label = null
	var o = VW.get("obj")
	if not (o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary):
		return
	var l := Label3D.new()
	l.name = "relay_label"
	l.text = RELAY_LABEL_TEXT
	l.font_size = 40
	l.outline_size = 12
	l.pixel_size = 0.0005
	l.fixed_size = true
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.double_sided = true
	l.modulate = RELAY_LABEL_COL
	l.outline_modulate = Color(0.05, 0.04, 0.02, 0.85)
	l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	l.render_priority = 2
	l.position = hex_world(float(o["hex"]["q"]), float(o["hex"]["r"]), 0.4) + Vector3(0.0, 0.0, -HS * 0.55)
	props.add_child(l)
	relay_label = l


# The battle camera's opening view (scenes/battle/battle.gd _begin uses this): it looks at a point 30% of the way from the
# player's fleet centre to the enemy's, from home_r away (the fleets' distance * 0.75, 130 to 210).
func home_view(units: Array) -> Dictionary:
	var pc := Vector3.ZERO
	var ec := Vector3.ZERO
	var np := 0
	var ne := 0
	for u in units:
		if str(u.get("side", "")) == "player":
			pc += hex_world(u["q"], u["r"])
			np += 1
		else:
			ec += hex_world(u["q"], u["r"])
			ne += 1
	pc /= maxf(1.0, np)
	ec = ec / maxf(1.0, ne) if ne > 0 else pc
	var target := pc.lerp(ec, 0.3)
	target.y = 0.0
	return {"target": target, "r": clampf(pc.distance_to(ec) * 0.75, 130.0, 210.0)}


# the camera's eye at the opening view (camera_rig _apply at a = -PI/2, b = home_b)
func home_eye(units: Array) -> Vector3:
	var hv := home_view(units)
	return (hv["target"] as Vector3) + Vector3(0.0, cos(BEACON_VIEW_B), sin(BEACON_VIEW_B)) * float(hv["r"])


# a node's transform relative to an ancestor (before either is in the tree)
static func _rel_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var p: Node = node
	while p != null and p != ancestor:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


func _planet() -> void:
	var meta = VW.get("map")
	if not (meta is Dictionary) or not meta.has("planet"):
		return
	var pl = meta["planet"]
	if not (pl is Dictionary) or not pl.has("q"):
		return
	# battle.js planetEdge: R * 1.5 * HEX_S + HEX_S / 2
	var rad: float = float(pl.get("R", PLANET_R_DEFAULT)) * PLANET_EDGE_K * HS + HS * 0.5 if pl.has("R") else 40.0
	var sp := SphereMesh.new()
	sp.radius = rad
	sp.height = rad * 2.0
	sp.radial_segments = 192   # issue 1765: a smooth limb when the planet fills half the frame
	sp.rings = 96
	var mi := MeshInstance3D.new()
	mi.mesh = sp
	# Keep the map's radius and sink 78% of it. At radius 50: centre -39, cap 11, board-plane chord about 63.
	mi.position = hex_world(pl.q, pl.r, -rad * 0.78)
	props.add_child(mi)
	planet_node = mi
	# Issue 1765 (R419, Planets V2): the planet's surface comes from world_planet.gd. Rocky and barren worlds draw the
	# authored 8K R01 relief, turned and tinted per battle; terran, ice and volcanic worlds bake a 4K surface with a
	# relief map. The campaign map's icon shader is no longer used here.
	var seed_v := int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var look_kind: int = PLANET_LOOKS[posmod(seed_v, PLANET_LOOKS.size())]
	# Issue 1434 (LOAD32): the rocky and barren looks draw the two 8K R01 maps, 853 MB with mips, uploaded in one frame
	# whatever thread asks (682 ms of a 910 ms cold title frame, 914 ms warm). Under the title menu there is no loading
	# cover to hide that, so the title's board takes the next baked look (4K maps) unless this run already holds R01.
	if title_backdrop and not PL.r01_uploaded():
		var at := posmod(seed_v, PLANET_LOOKS.size())
		for i in PLANET_LOOKS.size():
			var k: int = PLANET_LOOKS[(at + i) % PLANET_LOOKS.size()]
			if PL.uses_r01(k): continue
			look_kind = k
			break
	var sun := mi.position + sun_dir.normalized() * 100000.0
	var shell := MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = rad * 1.03
	ss.height = rad * 2.06
	ss.radial_segments = 128
	ss.rings = 64
	shell.mesh = ss
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.position = mi.position
	props.add_child(shell)
	planet_pending = true
	planet_t0 = Time.get_ticks_msec()
	planet_ready_ms = -1
	mi.set_meta("planet_look", look_kind)
	var gen := built
	await PL.install_board(mi, shell, look_kind, seed_v, sun, title_backdrop)
	if built == gen:
		planet_pending = false   # an older build's install never clears a newer build's wait
		planet_ready_ms = Time.get_ticks_msec() - planet_t0   # Neon item 7: when the planet itself finished


# issue 1519: a left battle stays in the tree switched off (PROCESS_MODE_DISABLED) while main.gd frees it in slices
# behind the title; its awaits still wake there, so a build or wait under way stops as it would out of the tree
func _parked() -> bool:
	return not is_inside_tree() or not can_process()


# Issue 1765: the battle's loading cover waits for the board planet's maps. The maps start loading when the board is
# built, alongside the world's bakes, so the 20 s cap counts from then, not after the world is ready (Artoo, PR 1776).
# Maps that miss the cover are never swapped in mid-battle (a late 4K or 8K upload would hitch the first turns): the
# planet keeps its lit stand-in for this battle, and the finished bake stays cached for the next.
func wait_planet() -> void:
	while planet_pending and Time.get_ticks_msec() - planet_t0 < 20000:
		await get_tree().process_frame
		if _parked(): return   # issue 1434: a left battle waits two draws out of the tree before its free
	if planet_pending and is_instance_valid(planet_node):
		planet_node.set_meta("planet_frozen", true)
		push_warning("[planet] board planet maps missed the loading cover; the stand-in stays for this battle")
	if is_instance_valid(planet_node):
		# the PC load proof reads this line (issue 1765)
		# Neon item 7: the planet's own ready time, not when the battle got round to asking (it waits on the world first)
		print("[planet] board planet ready in %d ms after board build (cover asked at %d ms): %s, look %s%s; video memory %.0f MB, static memory peak %.0f MB" % [
			planet_ready_ms if planet_ready_ms >= 0 else Time.get_ticks_msec() - planet_t0, Time.get_ticks_msec() - planet_t0, str(planet_node.get_meta("planet_code", "stand-in")),
			str(planet_node.get_meta("planet_look", "?")), ", FROZEN (missed the cover)" if planet_node.get_meta("planet_frozen", false) else "",
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, OS.get_static_memory_peak_usage() / 1048576.0])


# issue 1236: a dead cruiser or capital's hex became a wreck in the rules ("wreck" event). The board marks it as it marks
# a wreck the map started with: the hex joins the blocked terrain (its edge shows with the grid, Z, as every rock and
# hulk hex does), with the same scatter of torn rock and plate, and the ship's own pieces settle inside it (fx_death
# _leash). hull: also lay the map's burnt hulk there, for a death that left no pieces (or a battle without the effects).
func add_wreck(id: String, q: int, r: int, hull := false, fac := "") -> void:
	if _put_wreck(id, q, r, hull, fac):
		_rebuild_edges()


func _put_wreck(id: String, q: int, r: int, hull: bool, fac: String) -> bool:
	var k := key(q, r)
	if not index.has(k):
		return false
	var T: Dictionary = VW.get("terrain", {}) if VW.get("terrain") is Dictionary else {}
	VW["terrain"] = T
	var fresh := not wrecks.has(id)
	wrecks[id] = k
	T[k] = "hulk"
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("wreck|%s|%s" % [id, k])
	var c := hex_world(q, r)
	var faction := fac if fac != "" else _unit_faction(id)
	if hull and not wreck_hulls.has(id):
		wreck_hulls[id] = true
		faction = _hulk(c, rng, faction)
	if fresh:
		_hulk_bits(c, rng, faction)
	return fresh


func _rebuild_edges() -> void:
	for n in [edges, gas_edges, hazard_edges, solid_edges, cover_edges, hover_edges]:
		if is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_terrain_edges()
	_edge_gains(BL.spec())


# Issue 1446: the strip at the board edge where the next reinforcements come in, shown from the warning round until
# they land (battle_api arrival_strip). keys: "q,r" -> true; side "enemy" or "player"; an empty dictionary clears it.
# Its own mesh in the shared line style, with the slow shimmer of the other zone edges, shown in every board look.
var arrival_edge: MeshInstance3D
var arrival_key := ""


func set_arrival(keys: Dictionary, side := "enemy") -> void:
	var k := side + "|" + ",".join(PackedStringArray(keys.keys()))
	if keys.is_empty():
		k = ""
	if k == arrival_key:
		return
	arrival_key = k
	if is_instance_valid(arrival_edge):
		arrival_edge.queue_free()
	arrival_edge = null
	if keys.is_empty():
		return
	arrival_edge = _edge_mesh(self, "ArrivalEdge", LS.material(true), keys, LS.ROLE["edge_arrive_enemy" if side == "enemy" else "edge_arrive_ally"])


# issue 1446: the outline of every hex an inspected enemy can reach next turn (one edge around the area, never a fill,
# so it still reads as a shape when the enemy can reach most of the board)
var reach_edge: MeshInstance3D
var reach_key := ""


func set_reach(keys: Dictionary) -> void:
	var k := ",".join(PackedStringArray(keys.keys())) if not keys.is_empty() else ""
	if k == reach_key:
		return
	reach_key = k
	if is_instance_valid(reach_edge):
		reach_edge.queue_free()
	reach_edge = null
	if keys.is_empty():
		return
	reach_edge = _edge_mesh(self, "ReachEdge", LS.material(true), keys, LS.ROLE["edge_reach_enemy"])


# area (issue 3111 run 2, Ryan Dec 11 polish): every cell of a map hole the blocked line crosses, a subtle perimeter rim
# around the stronger on-line blockers, so a station's whole blocking area shows without overpowering the 3D scene
func show_blockers(hexes: Array, area: Array = []) -> void:
	if not is_instance_valid(blocker_highlights): return
	for child in blocker_highlights.get_children():
		blocker_highlights.remove_child(child)
		child.queue_free()
	var on_line := {}
	for h in hexes: on_line[key(h["q"], h["r"])] = true
	var faint: Color = LS.ROLE["blocker"]
	faint.a = 0.26
	var line_col: Color = LS.ROLE["blocker"]
	line_col.a = 0.78
	for h in area:
		if not on_line.has(key(h["q"], h["r"])): BV.outline(blocker_highlights, hex_world(h["q"], h["r"]), faint, 0.34, true, 0)
	for h in hexes:
		BV.outline(blocker_highlights, hex_world(h["q"], h["r"]), line_col, 0.56, true, 1)
