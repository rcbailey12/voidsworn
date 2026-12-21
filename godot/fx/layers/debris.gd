extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
# Issue 2419, layer-split effects experiment: the DEBRIS layer (thrown matter: hull fragments, plates, chips and shards).
# Hit debris is optional. Death fragments and their pooled plate finish stay shared with the layer switch off.
#
# What it changes, all inside today's pools (no new nodes, no lights, no flashes):
#   hit_debris   heavy and ordinary hull hits (fx_weapons.gd _throw_debris): a graded throw instead of one even handful,
#                a couple of big plates that peel off slowly, a band of mid plates and ribs, and a fan of small fast chips;
#                each tier tumbles at its own rate and the small ones cool first.
#   death_cloud  the core throw of a big death (fx_death.gd _throw_frags): the same graded throw out of the bite, painted
#                from the hull, on top of today's physics plates; Glasswrights throw panes and splinters of glass.
#   dress_plate  the pooled physics plates: the ship's own metal (not near-black), a hot torn rim that cools white-gold,
#                faction rim, dark; Glasswright plates match the hull and catch light briefly on the cut edge.
# It draws from its own random sequence, so the other layers' random draws stay the same with this layer on.

const LOOK := preload("res://fx/faction_look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const LOW_REPAIR_CARD := "wpn_impact_energy_core"   # issue 4212: the one combat card a Low repair draws besides its motes

const PLATE_SHADER := """
shader_type spatial;
render_mode cull_disabled, fog_disabled;
global uniform float scene_t;
global uniform float fx_gain;
instance uniform float spawn_t = -100.0;
instance uniform vec3 rim_col = vec3(0.0);
instance uniform vec3 paint = vec3(0.0);
instance uniform vec3 scorch_col = vec3(0.0);
instance uniform vec4 chart_u = vec4(0.0);
instance uniform vec2 chart_v = vec2(0.0);
// Issue 3064: the struck hull's own finish (roughness, metallic, specular, normal-map strength).
instance uniform vec4 skin_finish = vec4(0.64, 0.4, 0.5, 0.0);
instance uniform float glass = 0.0;
// Issue 3064 run 2: x the hull's micro-detail cycles per world unit, y its inside chart's cycles per world unit, z this
// mesh's world units per mesh unit (1 on a Jolt plate, the throw scale on a pilot scrap).
instance uniform vec3 surface_k = vec3(0.0, 0.0, 1.0);
uniform bool textured = false;
uniform bool has_orm = false;
uniform sampler2D hull_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D hull_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D hull_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// The hull's faction micro-detail layer (issue 1777), as the live hull draws it over its paint.
uniform bool has_detail = false;
uniform sampler2D detail_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// The back face: the hull's own authored inside (Interior Kit liner or Glasswright glass), never a flat colour.
uniform bool has_inner = false;
uniform bool inner_trusted = false;
uniform bool inner_has_orm = false;
uniform vec3 inner_tint = vec3(1.0);
uniform vec3 inner_finish = vec3(0.7, 0.3, 0.0);
uniform sampler2D inner_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D inner_orm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D inner_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// A pilot scrap's cut and underside surface: every face of it is the plate's back (no rim, wall or outer face).
uniform bool backing = false;
""" + RUPTURE.SECTION_UNIFORMS + RUPTURE.SECTION + """
varying vec3 lp;
varying float rim;
varying float wall;
varying float side;
varying vec2 flat_uv;
varying vec3 local_n;
float eh(vec3 p) { return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }
float en(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(eh(i), eh(i + vec3(1.0, 0.0, 0.0)), f.x), mix(eh(i + vec3(0.0, 1.0, 0.0)), eh(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(eh(i + vec3(0.0, 0.0, 1.0)), eh(i + vec3(1.0, 0.0, 1.0)), f.x), mix(eh(i + vec3(0.0, 1.0, 1.0)), eh(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
// The hit fragments' normal-map basis: built from the hull chart's own screen gradients.
vec3 mapped_normal(vec3 n, vec3 dx, vec3 dy, vec2 ux, vec2 uy, vec2 tilt) {
	vec3 t = cross(dy, n) * ux.x + cross(n, dx) * uy.x;
	vec3 b = cross(dy, n) * ux.y + cross(n, dx) * uy.y;
	float scale = max(dot(t, t), dot(b, b));
	return normalize(n + (t * tilt.x + b * tilt.y) * inversesqrt(max(scale, 1e-12)));
}
// COLOR: r 0 at the plate's middle to 1 on its torn rim, g 1 on the torn wall, b 1 on the outer face (across the wall, 0
// at the inner face). UV is the flat plate before its fold, in world units, so the hull chart does not stretch over the bend.
void vertex() {
	lp = VERTEX;
	local_n = NORMAL;
	rim = COLOR.r; wall = COLOR.g; side = COLOR.b * 2.0 - 1.0; flat_uv = UV;
	if (backing) {
		// The scrap's own geometry has no plate chart: project its local shape along its flattest axis instead.
		vec3 a = abs(NORMAL);
		flat_uv = a.y >= max(a.x, a.z) ? VERTEX.xz : (a.x >= a.z ? VERTEX.zy : VERTEX.xy);
		rim = 0.0; wall = 0.0; side = -1.0;
	}
}
void fragment() {
	float age = max(scene_t - spawn_t, 0.0);
	float g = en(lp * 9.0);
	float edge_n = en(lp * 5.0 + 3.0);
	vec2 chart = chart_u.xy + flat_uv.x * chart_u.zw + flat_uv.y * chart_v;
	vec2 cdx = dFdx(chart);
	vec2 cdy = dFdy(chart);
	vec3 px = dFdx(VERTEX);
	vec3 py = dFdy(VERTEX);
	// Outside: the dying ship's own paint, ORM and normal map at the patch the plate tore from (issue 3064, R546).
	vec3 skin = paint;
	vec3 orm = vec3(1.0);
	vec2 tilt = vec2(0.0);
	if (textured) {
		skin *= textureGrad(hull_color, chart, cdx, cdy).rgb;
		orm = has_orm ? textureGrad(hull_orm, chart, cdx, cdy).rgb : vec3(1.0);
		tilt = (textureGrad(hull_normal, chart, cdx, cdy).xy * 2.0 - 1.0) * skin_finish.w;
	}
	float scorch = smoothstep(0.78, 1.0, rim) * mix(0.25, 0.69, g) * (1.0 - wall);
	// The hull's micro-detail layer over the paint, at the hull's own scale (the live hull's grain and fine seams).
	vec2 dc = flat_uv * surface_k.z * surface_k.x;
	vec2 ddx = dFdx(dc);
	vec2 ddy = dFdy(dc);
	vec4 dt = has_detail ? textureGrad(detail_albedo, dc, ddx, ddy) : vec4(1.0, 1.0, 1.0, 0.0);
	vec2 dtilt = has_detail ? (textureGrad(detail_normal, dc, ddx, ddy).xy * 2.0 - 1.0) * dt.a * max(skin_finish.w, 1.0) : vec2(0.0);
	skin = mix(skin, skin * dt.rgb, dt.a);
	vec3 outside = mix(skin * (1.0 - 0.58 * scorch), scorch_col, 0.3 * scorch);
	// Inside and torn faces: the shared interior path (the same section roles as the hit fragments, wound and wreck).
	float back = (1.0 - wall) * (1.0 - step(0.0, side));
	vec4 room_finish;
	vec3 room = section_colour(lp * 4.0, wall > 0.5 ? clamp(0.5 - side * 0.5, 0.0, 1.0) : 0.72, wall > 0.5 ? 3 : 0,
		interior_roles, interior_cut, 0.0, interior_wall_max, room_finish);
	// The back face (Neon look r1): the hull's own inside material on its own chart scale, with its ORM and normal relief.
	// Untrusted (older) inside keeps only its texture's light and dark in the liner role, as the wreck interior does.
	// With no authored inside, the same plate seen bare: the hull map's light and dark in the liner role, its relief.
	vec3 lum = vec3(0.2126, 0.7152, 0.0722);
	vec2 ic = flat_uv * surface_k.z * surface_k.y + chart_u.xy * 3.7;
	vec2 idx = dFdx(ic);
	vec2 idy = dFdy(ic);
	vec3 inner;
	vec3 iorm;
	vec2 itilt;
	if (has_inner) {
		vec3 it = textureGrad(inner_color, ic, idx, idy).rgb;
		float im = dot(textureLod(inner_color, ic, 14.0).rgb, lum);
		inner = inner_trusted ? inner_tint * it : room * clamp(dot(it, lum) / max(im, 0.02), 0.4, 1.8);
		iorm = inner_has_orm ? textureGrad(inner_orm, ic, idx, idy).rgb : vec3(1.0, inner_finish.x, inner_finish.y);
		itilt = (textureGrad(inner_normal, ic, idx, idy).xy * 2.0 - 1.0) * inner_finish.z;
	} else {
		float sm = textured ? dot(textureLod(hull_color, chart, 14.0).rgb, lum) : 1.0;
		float sl = textured ? dot(textureGrad(hull_color, chart, cdx, cdy).rgb, lum) : 1.0;
		inner = (wall > 0.5 ? interior_roles[0] * room_finish.x : room) * clamp(sl / max(sm, 0.02), 0.4, 1.8) * mix(0.82, 1.12, g);
		iorm = vec3(room_finish.x * orm.r, clamp(0.62 + 0.16 * g, 0.0, 1.0), 0.36);
		itilt = -tilt;
	}
	vec3 base = mix(outside, inner, back);
	float metal = mix(clamp(skin_finish.y * (has_orm ? orm.b : 1.0), 0.0, 1.0), clamp(iorm.b, 0.0, 1.0), back);
	float rough = mix(clamp(skin_finish.x * (has_orm ? orm.g : 1.0) + 0.13 * scorch, 0.18, 0.96), clamp(iorm.g, 0.18, 0.96), back);
	float ao = mix(has_orm ? orm.r : 1.0, iorm.r, back);
	vec3 n = mapped_normal(NORMAL, px, py, cdx, cdy, tilt * (1.0 - back));
	n = mapped_normal(n, px, py, ddx, ddy, dtilt);
	n = mapped_normal(n, px, py, idx, idy, itilt * back);
	if (wall > 0.5) {
		// The torn wall: thin paint on the outer face, the darker liner on the inner face, bright torn alloy between.
		float skin_band = smoothstep(0.34, 0.42, side);
		float liner = 1.0 - smoothstep(-0.48, -0.40, side);
		vec3 torn = room * mix(0.74, 1.18, g);
		base = mix(mix(torn, inner, liner), outside * 0.59, skin_band);
		metal = mix(0.83, 0.27, max(skin_band, liner));
		rough = mix(0.32 + 0.15 * g, 0.72, max(skin_band, liner));
		ao = room_finish.x;
	}
	NORMAL = n;
	AO = ao;
	if (glass > 0.5) {
		// a pane of the Glasswright's own glass: smooth, bright where it faces the light, a rainbow fringe at grazing angles,
		// and the stored light inside fading slowly from the torn edge inward (never orange)
		float fres = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
		vec3 spectral = clamp(abs(fract(fres * 1.4 + lp.x * 0.9 + lp.z * 0.6 + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
		ALBEDO = base * mix(0.82, 1.0, g);
		METALLIC = 0.10;
		ROUGHNESS = clamp(rough * 0.55, 0.08, 0.32);
		SPECULAR = 0.9;
		// Issue 3064 run 3 (Neon look r2): the stored light fades in about a second, and only the torn edge holds it, so a
		// fresh pane reads as cut glass, not a glowing white paper strip (it was 2.6 s with a 1.1 edge)
		float stored = exp(-age / 0.9);
		float edge = smoothstep(0.55, 1.0, rim) * (0.55 + 0.45 * edge_n);
		vec3 light = rim_col * (0.04 + 0.6 * edge) * stored;
		EMISSION = (light + mix(rim_col, spectral, 0.75) * fres * (0.35 + 0.65 * stored)) * fx_gain;
	} else {
		// the torn rim starts white-hot along most of the edge, narrows and reddens to the faction rim colour, then goes
		// dark (about two seconds)
		ALBEDO = base;
		METALLIC = metal;
		ROUGHNESS = rough;
		SPECULAR = mix(skin_finish.z, 0.5, max(back, wall));
		float hot = exp(-age / 0.22);
		float warm = exp(-age / 3.0);
		float reach = mix(0.9, 0.55, hot);
		float edge = smoothstep(reach, 1.0, rim) * smoothstep(0.35 - 0.3 * hot, 0.65, edge_n) * (0.6 + 0.4 * g);
		// r4: the white-hot edge whitens the faction's own rim colour, never a fixed gold (Directorate stays blue-white)
		vec3 rim_hue = rim_col / max(max(rim_col.r, max(rim_col.g, rim_col.b)), 1e-3);
		vec3 heat = mix(rim_col * 0.6, mix(rim_col, mix(rim_hue, vec3(1.0), 0.55), 0.75), hot);
		EMISSION = heat * edge * (warm * 1.8 + hot * 1.5) * fx_gain;
	}
}
"""


static var _mat: ShaderMaterial = null


# Issue 1204: drop the cached plate material before quit (render/static_caches.gd lists this script).
static func clear_static() -> void:
	_mat = null


static func _needs_chorus(fx, only_factions: Array = []) -> bool:
	if not only_factions.is_empty():
		for raw in only_factions:
			if FactionIds.canon(str(raw)) == "chorus":
				return true
		return false
	if fx == null or not ("ships" in fx) or (fx.ships as Dictionary).is_empty():
		return true
	for s in (fx.ships as Dictionary).values():
		if s == null:
			continue
		if s is Object and not is_instance_valid(s):
			continue
		var raw: String = str(s.get("faction", "")) if s is Dictionary else (str(s.faction) if "faction" in s else "")
		if not raw.is_empty() and FactionIds.canon(raw) == "chorus":
			return true
	return false


# Issue 4212: the factions of the ships on the stage, for the Low substance warm-up.
static func _board_factions(fx) -> Array:
	var out := []
	if fx == null or not ("ships" in fx):
		return out
	for s in (fx.ships as Dictionary).values():
		if s == null or (s is Object and not is_instance_valid(s)):
			continue
		var raw: String = str(s.get("faction", "")) if s is Dictionary else (str(s.faction) if "faction" in s else "")
		if not raw.is_empty() and not out.has(raw):
			out.append(raw)
	return out


static func warm_paths_for(factions: Array = [], scoped := false) -> Dictionary:
	var out := motes_paths_for(factions)
	var need := not scoped and factions.is_empty()
	if not need:
		for raw in factions:
			if FactionIds.canon(str(raw)) == "chorus":
				need = true
				break
	if not need:
		return out
	for asset in ["tissue_tear", "ichor_jet"]:
		var slots: Array = RUPTURE.MAPS.get(asset, [])
		for slot in slots:
			var path: String = RUPTURE.DIR + asset + "_" + str(RUPTURE.FILES[slot]) + ".png"
			if ResourceLoader.exists(path, "Texture2D"):
				out[path] = "chorus"
	return out


# Issue 4212: the thrown substance card (fx.motes) of each faction on the board, in that faction's own bucket. fx.gd warms
# the combat cards only above Low, and Low now draws these cards too (fx_combat_vfx.draw), so the debris cover holds them on
# every quality. Above Low the combat cover already asks for the same paths and buckets, so nothing changes there.
static func motes_paths_for(factions: Array) -> Dictionary:
	var out := {}
	var cv = load("res://fx/fx_combat_vfx.gd")
	for card in motes_cards(factions):
		for channel in cv._channels(card):
			out[cv.atlas_path(card, channel)] = cv._bucket(card)
	return out


static func motes_cards(factions: Array) -> Array:
	var out := []
	var cv = load("res://fx/fx_combat_vfx.gd")
	for raw in factions:
		var f := FactionIds.canon(str(raw))
		if f.is_empty():
			continue
		var card := SUBSTANCE.card(f)
		if not card.is_empty() and not out.has(card) and cv.has_asset(card):
			out.append(card)
	return out


# issue 2419 r4 / issue 4106: fx.warmup draws the plate material under the loading cover (and Chorus rupture
# materials only when Chorus is in the battle or the roster is unscoped).
static func warm_mats(fx, only_factions: Array = []) -> Array:
	var out: Array = [plate_material()]
	if fx != null and str(fx.get("quality")) == "low":   # issue 4212: Low compiles its substance cards under the cover too
		var cv = load("res://fx/fx_combat_vfx.gd")
		var facs: Array = only_factions if not only_factions.is_empty() else _board_factions(fx)
		for card in motes_cards(facs):
			out.append(cv.material(fx, card))
		# the repair energy on the wounds draws on Low too (fx_special._repair_cue); its atlas is in fx_special.warm_paths_for
		if not facs.is_empty() and cv.has_asset(LOW_REPAIR_CARD):
			out.append(cv.material(fx, LOW_REPAIR_CARD))
	if _needs_chorus(fx, only_factions):
		var paths := warm_paths_for(["chorus"])
		for p in paths:
			ATLAS_STOCK.fetch(str(p), "chorus")
		out.append(RUPTURE.chitin_material(fx))
		out.append_array(RUPTURE.warm_mats(fx, ["tissue_tear", "ichor_jet"]))
	return out


# Issue 4106: kept-stage delta/arrival warmup when Chorus joins a later battle.
static func warm_factions(fx, factions: Array) -> Array:
	if factions.is_empty() or not _needs_chorus(fx, factions):
		return []
	var paths := warm_paths_for(["chorus"])
	for p in paths:
		ATLAS_STOCK.fetch(str(p), "chorus")
	return [RUPTURE.chitin_material(fx)] + RUPTURE.warm_mats(fx, ["tissue_tear", "ichor_jet"])


static func plate_material() -> ShaderMaterial:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = HULL.shared_shader(PLATE_SHADER, "death debris plate")
	return _mat


static func _rng(p: Vector3, t: float) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector4(snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01), snappedf(t, 0.001)))
	return r


static func _rdir(r: RandomNumberGenerator) -> Vector3:
	var z := r.randf() * 2.0 - 1.0
	var an := r.randf() * TAU
	var q := sqrt(1.0 - z * z)
	return Vector3(q * cos(an), q * sin(an), z)


static func _share(fx) -> float:
	return 1.0 if fx.quality == "max" else (0.3 if fx.quality == "low" else 0.75)


# One fragment straight into the shared pool, with this layer's own random sequence (fx.hit_fragment draws fx.rng).
static func _emit(fx, r: RandomNumberGenerator, p: Vector3, t: float, life: float, vel: Vector3, size: float, heat: float,
		spin: float, drag: float, paint: Color, profile: int, lead: bool, finish: Dictionary) -> void:
	var ax := _rdir(r)
	var particle := POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life),
		Vector4(ax.x, ax.y, ax.z, spin), Vector4(size * fx.unit, r.randf(), -1 - profile if lead else profile, drag),
		Vector4(paint.r, paint.g, paint.b, heat))
	(fx.pools["plate"] as FRAGMENTS.Pool).emit(particle, finish)


static func _out(n: Vector3, v: Vector3, min_up: float) -> Vector3:
	var d: Vector3 = v.normalized() if v.length() > 1e-5 else n
	var up := d.dot(n)
	if up < min_up:
		d = (d + n * (min_up - up + 0.05)).normalized()
	return d


static func _profile(r: RandomNumberGenerator, glass: bool, rib: bool) -> int:
	var base: int = FRAGMENTS.GLASS if glass else (FRAGMENTS.RIB if rib else FRAGMENTS.PLATE)
	return base + r.randi() % FRAGMENTS.VARIANTS


# ---------------------------------------------------------------- hits

# Everything leaves the struck face. Organic matter is dispatched before any plate pool is touched.
static func hit_debris(fx, W, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int, speed: float, size: float,
		heat: float, fam: String, faction: String, macro: bool, target, response: Dictionary, surface_frame = null,
		organic := {}, severity := 1) -> void:
	if not organic.is_empty():
		var made := organic_throw(fx, organic, p, n, axis, T, size * k, speed * k, severity)
		for bit in made:
			W._note(fx, "drop", fam, bit[0], n, bit[1], 0.0, bit[2])
		return
	var r := _rng(p, T)
	var glass: bool = response.debris == "glass"
	var hot: bool = response.get("hot_plate", false)
	var paint: Color = fx.faction_info(faction).fragment_paint
	var share := _share(fx) * (1.3 if macro else 1.0)
	var n_lead := 1 if count < 4 else 2
	var n_mid := maxi(1, int(round(count * 1.0 * share)))
	var n_chip := maxi(2, int(round(count * (2.6 if glass else 2.0) * share)))
	if fx.quality == "low":
		n_lead = 1
		n_mid = 1
		n_chip = 2
	var surface_origin := surface_frame is Transform3D
	var finish := FRAGMENTS.source(target, p, n) if not surface_origin or W._surface_hull_present(target) else {}
	(fx.pools["plate"] as FRAGMENTS.Pool).bind_finish(finish, fx.now, T + 7.0)
	FRAGMENTS.with_interior(finish, faction)
	# a tangent frame on the plate, so the plates peel along it and the chips fan across it
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var t2 := n.cross(t1)
	var axis_n: Vector3 = axis.normalized() if axis.length() > 1e-4 else n
	# 1) the big plates: torn off the rim of the hole, slow, turning lazily, outliving everything else
	for j in n_lead:
		var a := r.randf() * TAU
		var tang := t1 * cos(a) + t2 * sin(a)
		var v := _out(n, axis_n * 0.35 + tang * 0.75 + n * 0.45, 0.35) * speed * k * r.randf_range(0.12, 0.22)
		var o := p if surface_origin else p + (n * 0.12 + tang * 0.22) * k
		if surface_origin: fx.record_surface_origin(target, "hit debris", o, surface_frame)
		var sz := size * k * (r.randf_range(4.3, 5.0) if j == 0 else r.randf_range(3.4, 4.0))
		var spin := r.randf_range(0.7, 1.8) * (1.0 if r.randf() < 0.5 else -1.0)
		_emit(fx, r, o, T + 0.03 + r.randf() * 0.05, r.randf_range(5.0, 6.5), v, sz, heat * 0.45 if hot else 0.0,
			spin, 0.55, paint, _profile(r, glass, false), true, finish)
		W._note(fx, "debris", fam, v, n, 5.0)
	# 2) mid plates and ribs: thrown out of the hole in a wide cone, tumbling
	for j in n_mid:
		var v := _out(n, axis_n + _rdir(r) * 0.75, 0.3) * speed * k * r.randf_range(0.3, 0.6)
		var spread := _rdir(r).slide(n)
		var o := p if surface_origin else p + (n * 0.14 + spread * 0.12) * k
		if surface_origin: fx.record_surface_origin(target, "hit debris", o, surface_frame)
		var sz := size * k * r.randf_range(2.2, 3.2)
		var spin := r.randf_range(2.5, 5.5) * (1.0 if r.randf() < 0.5 else -1.0)
		_emit(fx, r, o, T + 0.01 + r.randf() * 0.04, r.randf_range(3.2, 5.0), v, sz, heat * 0.75 if hot else 0.0,
			spin, 0.28, paint, _profile(r, glass, j % 2 == 0), false, finish)
		W._note(fx, "debris", fam, v, n, 3.2)
	# 3) chips: small, fast, hot first and cooling, spinning hard, in a tighter cone along the blow
	for j in n_chip:
		var v := _out(n, axis_n + _rdir(r) * 0.5, 0.25) * speed * k * r.randf_range(0.6, 1.15)
		var o := p if surface_origin else p + n * 0.16 * k
		if surface_origin: fx.record_surface_origin(target, "hit debris", o, surface_frame)
		var sz := size * k * r.randf_range(0.9, 1.7) * (0.8 if glass else 1.0)
		var spin := r.randf_range(7.0, 14.0) * (1.0 if r.randf() < 0.5 else -1.0)
		_emit(fx, r, o, T + r.randf() * 0.03, r.randf_range(1.4, 2.8), v, sz, heat if hot else 0.0,
			spin, r.randf_range(0.12, 0.3), paint, _profile(r, glass, j % 3 == 0), false, finish)
		W._note(fx, "debris", fam, v, n, 1.4)


# The leak stays attached to the pressured surface. Detached chips inherit the velocity of their own face.
static func organic_jet(fx, look: Dictionary, p: Vector3, n: Vector3, T: float, reach: float, life: float,
		part: String, parent: Node3D = null, width := 0.34) -> MeshInstance3D:
	return RUPTURE.draw(fx, part, "ichor_jet", look, p, n, Vector3.UP,
		Vector2(reach, reach * width / 0.40), T, life, Vector3.ZERO, parent)


static func organic_strut(fx, look: Dictionary, p: Vector3, axis: Vector3, reach: float, wreck: Node3D) -> void:
	RUPTURE.chitin(fx, look.chitin, p, axis, reach, fx.now, 1.0, Vector3.ZERO, wreck)


static func organic_throw(fx, look: Dictionary, p: Vector3, n: Vector3, axis: Vector3, T: float,
		size: float, speed: float, severity: int) -> Array:
	var r := _rng(p, T)
	var velocities := []
	var heavy_hit := severity >= 2
	var parts := [] if heavy_hit else ["tissue"]
	if severity > 0:
		var along := axis.slide(n).normalized()
		if along.is_zero_approx():
			along = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.BACK).normalized()
		var aim := (n + along * 0.78 + Vector3.UP * 0.25).normalized()
		var life := 0.68 if severity >= 2 else 0.42
		var width := 0.42 if severity >= 2 else 0.34
		# Issue 3019 run 2: a heavy hit's jet vents clear of the bowl and past the hull's outline (run 1 stayed inside it).
		var reach := size * (3.6 if heavy_hit else 5.4)
		if heavy_hit:
			width = 0.5
		var root := p + n * size * 0.16
		# Issue 3019 run 4: the heavy burst lies across the hull's face, not toward the viewer. `side` runs along the
		# hull level with the horizon (the shot's own side of it), `rise` up the face. Run 3 aimed the jet mostly down the
		# strike normal, at the camera, and rooted it under the dorsal tentacles and over the ventral sac (Neon look r3).
		var side := n.cross(Vector3.UP).normalized() if absf(n.y) < 0.95 else along
		if side.dot(along) < 0.0:
			side = -side
		var rise := Vector3.UP.slide(n).normalized() if absf(n.y) < 0.95 else n.cross(side).normalized()
		if heavy_hit:
			# The jet leaves from the lip level with the wound's middle (the mouth is about 1.1 size across), where the
			# lip shows, and arcs sideways and up past the hull's outline.
			aim = (side * 0.85 + rise * 0.55 + n * 0.35).normalized()
			root = p + side * size * 1.0 + n * size * 0.3
		if organic_jet(fx, look, root, aim, T, reach, life, "ichor", null, width) != null:
			velocities.append([aim * speed * 0.4, life, look.ichor])
		if heavy_hit:
			# Issue 3019: the heavy hit reads at cam 60 and 26 as a pressurized burst: a second, shorter fork of
			# dark ichor and a brief mist from the baked gas volume that thins and is gone in about a second (R529).
			var fork := (-side * 0.9 + rise * 0.2 + n * 0.35).normalized()
			organic_jet(fx, look, p - side * size * 1.0 + n * size * 0.28, fork, T + 0.03, reach * 0.85, life * 0.85, "ichor_fork", null, 0.46)
			# Run 3: run 2's two big mist cards drew a giant blurry beige banana across the aft hull (Neon look r2); run 3's
			# small dark puffs were near invisible (Neon look r3). Run 4: a short broken spray of mid-size umber puffs fanned
			# across the hull's face, up and to the shot's side, lit enough to part from the carapace, gone in about a second.
			rupture_mist(fx, p + n * size * 0.35, (rise * 0.65 + side * 0.3 + n * 0.5).normalized(), T, size * 5.0, 1.0,
				(rise * 0.6 + n * 0.8) * size * 1.6, 1.25, side)
	if severity >= 2:
		parts.append("chitin")
		if fx.quality != "low":
			if not heavy_hit:
				parts.append("tissue")
			if severity == 3:
				parts.append("chitin")
	for i in parts.size():
		var part: String = parts[i]
		var d := _out(n, axis.normalized() * 0.28 + n * 0.72 + _rdir(r) * 0.46, 0.34)
		var vel := d * speed * r.randf_range(0.25, 0.57)
		var born := T + i * 0.015
		var life := 0.62 + r.randf_range(0.0, 0.15)
		if part == "chitin":
			if RUPTURE.chitin(fx, look.chitin, p, d, size * 1.6, born, life, vel) != null:
				velocities.append([vel, life, look.chitin])
			continue
		var bit := RUPTURE.draw(fx, part, "tissue_tear", look, p + n * size * 0.10, d, Vector3.UP,
			Vector2(2.9, 1.0) * size, born, life, vel, null, Vector2(0, 9) if severity < 2 else Vector2(0, 15))
		if bit != null:
			velocities.append([vel, life, look[part]])
	return velocities


# Issue 3019: a short pressurized mist for a Chorus rupture, from the shared baked gas volume in the Chorus wound
# colour (dark umber, never lime or bone). Nothing lingers (R529).
# Run 3: run 2 scaled one card up to the whole reach and lifted it toward tan, which drew a smooth beige banana on the
# hit and a C-arc on the split (Neon look r2). Now `length` is the reach of a broken spray: several small dark puffs
# fanned around the axis, each a fraction of it, staggered and gone fast. `strength` scales their density.
# Run 4: run 3's puffs (0.26 to 0.40 of a 3.4 size reach, tone 0.15, under 0.6 s) were near invisible at cam 60 (Neon
# look r3). The puffs are bigger, a little lighter (still umber, never beige or bone), live a little longer, and fan
# across `across` (the hull's face) so the spray spreads over the screen instead of pointing at the camera.
# Run 5: the heavy hit's mist missed its peak frame (impact + 0.16 s) and showed only at + 0.40 s as a muddy smudge over
# the tan ribs (Neon look r4). All puffs are born within 0.03 s, start a little clear of the skin (the soft depth fade
# hid them against the hull), fade in over 0.06 s, and the tone is a darker umber that holds against sunlit chitin.
const MIST_TONE := Vector3(0.17, 0.085, 0.05)
const MIST_FADE_IN := 0.06
const MIST_PUFFS := 7
static func rupture_mist(fx, p: Vector3, axis: Vector3, T: float, length: float, life: float, drift: Vector3,
		strength := 1.0, across := Vector3.ZERO) -> Array:
	var puffs := []
	var r := _rng(p, T + 0.37)
	var dir := axis.normalized() if not axis.is_zero_approx() else Vector3.UP
	var side := across.slide(dir).normalized() if not across.slide(dir).is_zero_approx() else \
		dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	var lift := dir.cross(side).normalized()
	var count := MIST_PUFFS if fx.quality != "low" else 3
	for i in count:
		var fan := (dir + side * r.randf_range(-0.95, 0.95) + lift * r.randf_range(-0.25, 0.25)).normalized()
		if i < 2:
			# A couple of puffs climb past the dorsal outline, where they read against space.
			fan = (fan + Vector3.UP * 0.55).normalized()
		var start := p + fan * length * r.randf_range(0.08, 0.36)
		var span := length * r.randf_range(0.36, 0.52)
		var born := T + r.randf_range(0.0, 0.03)
		var last := life * r.randf_range(0.6, 0.9)
		var mist: MeshInstance3D = load("res://fx/fx_damage_plume.gd").puff(fx, "chorus", start, fan, born, span, last,
			strength * r.randf_range(0.8, 1.0), drift * r.randf_range(0.6, 1.1) + fan * span * 0.6, 0.85, 1.0)
		if mist != null:
			var m := mist.material_override as ShaderMaterial
			m.set_shader_parameter("colour_sheath", MIST_TONE)
			m.set_shader_parameter("split_wisp_tint", MIST_TONE)
			m.set_shader_parameter("fade_in_s", MIST_FADE_IN)
			puffs.append(mist)
	return puffs


static func organic_death_throw(fx, look: Dictionary, paint: Dictionary, p: Vector3, n: Vector3, axis: Vector3,
		size: float, speed: float, inherited: Vector3, gristle: bool) -> void:
	var T: float = fx.now
	var r := _rng(p, T)
	var parts := ["scute", "tissue", "scute_chip"]
	if fx.quality != "low":
		parts.append("tissue")
	if gristle:
		# Issue 3019: the main split faces throw a burst of chitin shards, not one or two plates.
		parts.append_array(["scute_chip", "scute", "scute_chip"] if fx.quality != "low" else ["scute_chip"])
	if gristle:
		parts.append("gristle")
	for i in parts.size():
		var part: String = parts[i]
		var d := _out(n, axis * 0.28 + n * 0.72 + _rdir(r) * 0.46, 0.34)
		var vel := inherited + d * speed * r.randf_range(0.25, 0.57)
		var born := T + i * 0.015
		var life := 0.72 + r.randf_range(0.0, 0.20)
		if part == "scute" or part == "scute_chip":
			var scale := size * (1.6 if part == "scute" else 0.92)
			RUPTURE.chitin(fx, look.chitin, p, d, scale, born, life, vel, null, part, paint)
		else:
			# Issue 3019 run 4: torn tissue and gristle are broken solid chunks in the tissue and chitin tones. Run 3 drew
			# them from the tear bake's flat strand cards, which read as rigid parallel pink comb strips off the split
			# (Neon look r3).
			var tone: Color = look.chitin if part == "gristle" else look.tissue
			RUPTURE.chitin(fx, tone, p + n * size * 0.10, d, size * (1.25 if part == "gristle" else 1.05) * r.randf_range(0.84, 1.14),
				born, life, vel, null, part)


# ---------------------------------------------------------------- deaths

# The core throw out of the bite (fx_death.gd _throw_frags): today's physics plates (same calls, same counts) plus a
# graded cloud of pooled fragments painted from the hull at the bite. p is just outside the bite, out_w its outward.
static func death_cloud(fx, D, s, p: Vector3, out_w: Vector3, inherited: Vector3, big: bool, frame = null) -> void:
	# The real cut supplies the big solid glass. A full-size second hull of pilot plates hides it, so only a few small
	# panes of the hull's own glass fly with the cut (issue 3064 run 2: the slice Prism threw no Jolt debris at all).
	if D._glass_shard_death(s):
		D._spawn_ship_debris(fx, s, p, inherited + out_w * s.hull.L * 0.05, 3 if big else 2, s.hull.L * 0.03,
			D.STORY_DEBRIS_DAMP if fx.death_story else 0.0, false, frame)
		return
	var L: float = s.hull.L
	var wet: Dictionary = D.rupture_palette(s)
	if not wet.is_empty():
		organic_death_throw(fx, wet, D._debris_spec(s).get("surface_finish", {}), p, out_w, out_w, L * 0.038, L * 0.32, inherited, true)
		return
	var key := PILOT.death_key(s)
	var pose: Transform3D = frame if frame is Transform3D else s.xf()
	var on_surface: bool = frame is Transform3D and D._pilot_surface_death(s)
	if D._sunward_tear(s):
		if PILOT.fracture(fx, s, key, pose, inherited, p):
			if on_surface: fx.record_surface_origin(s, "death debris", p, pose)
			# Issue 3064 run 2: a few Jolt plates in the Vigil's own finish fly with the authored scrap.
			D._spawn_ship_debris(fx, s, p, inherited + out_w * L * 0.05, 3 if big else 2, L * 0.025,
				D.STORY_DEBRIS_DAMP if fx.death_story else 0.0, false, frame)
		else:
			D._spawn_pilot_fallback(fx, s, p, inherited + out_w, L * 0.03, D.STORY_DEBRIS_DAMP, frame)
		return
	if fx.death_story:
		D._spawn_ship_debris(fx, s, p, inherited, 6 if big else 4, L * 0.012, D.STORY_DEBRIS_DAMP, false, frame)
		D._spawn_ship_debris(fx, s, p, inherited, 2, L * 0.03, D.STORY_DEBRIS_DAMP, false, frame)
	else:
		D._spawn_ship_debris(fx, s, p, inherited, 10 if big else 7, L * 0.012, 0.0, false, frame)
		D._spawn_ship_debris(fx, s, p, inherited, 4 if big else 3, L * 0.03, 0.0, false, frame)
	if not fx.pools.has("plate"):
		return
	var T: float = fx.now
	var r := _rng(p, T)
	var style := str(D.dstyle(s).get("style", ""))
	var glass := style == "shatter"
	var organic: bool = s.faction == "chorus"
	if organic:
		return
	var hot: bool = s.faction in ["sunward", "hullbreakers"]
	var paint := FRAGMENTS.fallback_paint(s.faction)
	if glass:
		# whole panes shear off too: three more of the big pooled plates (dressed as glass by dress_plate)
		D._spawn_ship_debris(fx, s, p, inherited, 3, L * 0.03, D.STORY_DEBRIS_DAMP if fx.death_story else 0.0)
	var out := out_w
	out.y *= 0.3
	out = out.normalized() if out.length() > 1e-4 else Vector3.RIGHT
	var finish := FRAGMENTS.death_source(s, p, out, frame)
	if not finish.is_empty(): paint = finish.get("tint", paint)
	(fx.pools["plate"] as FRAGMENTS.Pool).bind_finish(finish, fx.now, T + 9.0)
	FRAGMENTS.with_interior(finish, s.faction)
	var share := _share(fx) * (1.5 if big else 1.0)
	var n_lead := 3 if big else 2
	var n_mid := int(round((10 if not glass else 12) * share))
	var n_chip := int(round((22 if not glass else 44) * share))
	var origin := p if on_surface else p - out * L * 0.02
	if on_surface: fx.record_surface_origin(s, "death debris", origin, pose)
	# lateral, in the board plane: the cloud spreads round the break, mostly forward out of the bite
	var side := out.cross(Vector3.UP).normalized()
	var dirf := func(bias: float) -> Vector3:
		var a := r.randf_range(-PI, PI) * (1.0 - bias * 0.55)
		var d := out * cos(a) + side * sin(a)
		d.y = r.randf_range(-0.18, 0.28)
		return d.normalized()
	for j in n_lead:
		var d: Vector3 = dirf.call(0.8)
		var v: Vector3 = inherited + d * L * r.randf_range(0.05, 0.10)
		var sz := L * r.randf_range(0.038, 0.05) * (0.8 if glass else 1.0)
		_emit(fx, r, origin if on_surface else origin + d * L * 0.02, T + r.randf() * 0.06, r.randf_range(7.0, 9.0), v, sz,
			0.5 if hot else 0.0, r.randf_range(0.5, 1.4) * (1.0 if r.randf() < 0.5 else -1.0), 0.45, paint,
			_profile(r, glass, false), true, finish)
	for j in n_mid:
		var d: Vector3 = dirf.call(0.5)
		var v: Vector3 = inherited + d * L * r.randf_range(0.12, 0.26)
		var sz := L * r.randf_range(0.018, 0.032) * (0.85 if glass else 1.0)
		_emit(fx, r, origin if on_surface else origin + d * L * 0.015, T + r.randf() * 0.05, r.randf_range(4.5, 6.5), v, sz,
			0.8 if hot else 0.0, r.randf_range(2.0, 5.0) * (1.0 if r.randf() < 0.5 else -1.0), 0.6, paint,
			_profile(r, glass, j % 2 == 0), false, finish)
	for j in n_chip:
		var d: Vector3 = dirf.call(0.2)
		var v: Vector3 = inherited + d * L * r.randf_range(0.25, 0.55)
		var sz := L * r.randf_range(0.007, 0.014) * (0.8 if glass else 1.0)
		_emit(fx, r, origin, T + r.randf() * 0.04, r.randf_range(2.4, 4.0) * (1.3 if glass else 1.0), v, sz,
			1.0 if hot else 0.0, r.randf_range(6.0, 13.0) * (1.0 if r.randf() < 0.5 else -1.0), r.randf_range(0.7, 1.1),
			paint, _profile(r, glass, j % 3 == 0), false, finish)


# Beat, ram and craft flecks use the hit fragment pool and the same finish
# as the main throw. Chorus scutes use the live shell over the shared tissue.
static func death_fragment(fx, s, p: Vector3, t: float, life: float, vel: Vector3,
		size: float, heat: float, spin: float, drag: float) -> void:
	var axis := vel.normalized() if not vel.is_zero_approx() else Vector3.UP
	var finish := FRAGMENTS.death_source(s, p, axis)
	if s.faction == "chorus":
		var look := RUPTURE.palette(RUPTURE.interior_of(s.faction))
		RUPTURE.chitin(fx, look.chitin, p, axis, size, t, life, vel, null, "scute_chip", finish)
		return
	shed(fx, s.faction, p, t, life, vel, size, heat, spin, drag, finish)


static func shed(fx, faction: String, p: Vector3, t: float, life: float, vel: Vector3, size: float, heat: float,
		spin: float, drag: float, finish: Dictionary) -> void:
	if not fx.pools.has("plate"): return
	var pool := fx.pools["plate"] as FRAGMENTS.Pool
	pool.bind_finish(finish, fx.now, t + life)
	FRAGMENTS.with_interior(finish, faction)
	var paint: Color = finish.get("tint", FRAGMENTS.fallback_paint(faction))
	var r := _rng(p + vel * 0.01, t)
	var warm: bool = faction in ["sunward", "hullbreakers"]
	_emit(fx, r, p, t, life, vel, size / maxf(fx.unit, 0.001), heat if warm else 0.0, spin, drag,
		paint, _profile(r, faction == "glasswrights", false), false, finish)


# One material per hull finish (colour, ORM and normal map) and faction, shared by all body plates of that hull. The UV
# patch, finish and cooling are per instance, so a recycled plate cannot keep old paint (issue 3064, R546).
static func dress_plate(fx, mesh: MeshInstance3D, piece: Dictionary, rim: Color) -> void:
	var faction := str(piece.get("faction", LOOK.FALLBACK))
	var skin: Dictionary = piece.get("surface_finish", {})
	var maps: Array = skin.get("maps", [null, null, null])
	mesh.material_override = plate_for(fx, maps, faction, skin.get("detail", []), skin.get("inner", {}))
	# Issue 4125: torn plates receive the battle front fill and their source hull's rim layer (never Glasswrights),
	# resetting cleanly on pool reuse.
	light_plate(mesh, faction, int(piece.get("rim_layer", 0)))
	# What the plate wears, for the probes: the hull's texture, its solid material, or (no hull to read) the faction paint.
	mesh.set_meta("debris_finish", "hull_texture" if maps[0] != null else ("hull_solid" if not skin.is_empty() else "faction_fallback"))
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() == "dummy": return
	var uv: Vector2 = skin.get("uv", Vector2.ZERO)
	var u: Vector2 = skin.get("u", Vector2.ZERO)
	var v: Vector2 = skin.get("v", Vector2.ZERO)
	var factors: Vector4 = skin.get("finish", Vector4(0.64, 0.40, 0.5, 0.0))
	var detail: Array = skin.get("detail", [])
	mesh.set_instance_shader_parameter("surface_k", Vector3(float(detail[2]) if detail.size() == 3 else 0.0,
		float(skin.get("inner", {}).get("density", 0.0)), 1.0))
	mesh.set_instance_shader_parameter("spawn_t", fx.now)
	mesh.set_instance_shader_parameter("rim_col", rim)
	mesh.set_instance_shader_parameter("scorch_col", LOOK.scorch(faction))
	mesh.set_instance_shader_parameter("paint", skin.get("tint", FRAGMENTS.fallback_paint(faction)))
	mesh.set_instance_shader_parameter("chart_u", Vector4(uv.x, uv.y, u.x, u.y))
	mesh.set_instance_shader_parameter("chart_v", v)
	mesh.set_instance_shader_parameter("skin_finish", Vector4(factors.x, factors.y, factors.z, float(skin.get("normal_scale", 0.0))))
	mesh.set_instance_shader_parameter("glass", 1.0 if faction == "glasswrights" else 0.0)


# The battle lights thrown metal takes: the front fill always, and its hull's own rim layer except on Glasswright glass.
static func light_plate(mesh: MeshInstance3D, faction: String, rim_layer: int) -> void:
	var rim_mask := RENDER_LOOK.RIM_LAYER | RENDER_LOOK.RIM_SOFT_LAYER
	STAGE_IN.clear_visible_layer(mesh, RENDER_LOOK.FRONT_LAYER | rim_mask)
	STAGE_IN.add_visible_layer(mesh, RENDER_LOOK.FRONT_LAYER)
	if faction != "glasswrights" and rim_layer & rim_mask != 0:
		STAGE_IN.add_visible_layer(mesh, rim_layer & rim_mask)


# The plate material for one hull finish: its own maps and micro-detail outside, the hull's own authored inside on the
# back face, its faction's interior roles on the torn wall. The cache key leads with the faction and the three hull
# maps (the kept-stage check reads them there).
static func plate_for(fx, maps: Array, faction: String, detail := [], inner := {}, backing := false) -> ShaderMaterial:
	var cache: Dictionary = fx.dstate.get_or_add("body_plate_materials", {})
	var inner_maps: Array = inner.get("maps", [null, null, null])
	var key := [faction, maps[0], maps[1], maps[2], detail.slice(0, 2), inner_maps, inner.get("tint"), backing]
	if not cache.has(key):
		var mat := plate_material().duplicate() as ShaderMaterial
		RUPTURE.bind_interior(mat, RUPTURE.interior_of(faction))
		if maps[0] != null:
			mat.set_shader_parameter("textured", true)
			mat.set_shader_parameter("hull_color", maps[0])
			mat.set_shader_parameter("has_orm", maps[1] != null)
			if maps[1] != null: mat.set_shader_parameter("hull_orm", maps[1])
			if maps[2] != null: mat.set_shader_parameter("hull_normal", maps[2])
		if detail.size() == 3:
			mat.set_shader_parameter("has_detail", true)
			mat.set_shader_parameter("detail_albedo", detail[0])
			mat.set_shader_parameter("detail_normal", detail[1])
		if inner_maps[0] != null:
			var tint: Color = inner.get("tint", Color.WHITE)
			var f: Vector2 = inner.get("finish", Vector2(0.7, 0.3))
			mat.set_shader_parameter("has_inner", true)
			mat.set_shader_parameter("inner_trusted", bool(inner.get("trusted", false)))
			mat.set_shader_parameter("inner_tint", Vector3(tint.r, tint.g, tint.b))
			mat.set_shader_parameter("inner_finish", Vector3(f.x, f.y, float(inner.get("normal_scale", 0.0)) if inner_maps[2] != null else 0.0))
			mat.set_shader_parameter("inner_color", inner_maps[0])
			mat.set_shader_parameter("inner_has_orm", inner_maps[1] != null)
			if inner_maps[1] != null: mat.set_shader_parameter("inner_orm", inner_maps[1])
			if inner_maps[2] != null: mat.set_shader_parameter("inner_normal", inner_maps[2])
		mat.set_shader_parameter("backing", backing)
		cache[key] = mat
	return cache[key]


# Issue 3064 run 2 (Neon look r1: the pilot scrap's backs were dull flat grey): a pilot scrap's cut and underside surface
# wears the same back face as a Jolt plate, the hull's own authored inside on its chart scale, never a flat colour.
# The thrower sets the scrap's world units per mesh unit per instance (pilot.gd _scale_backing, surface_k.z).
static func backing_material(fx, source, faction: String) -> ShaderMaterial:
	var finish: Dictionary = source.get_meta("plate_backing_finish", {})
	if not source.has_meta("plate_backing_finish"):
		finish = FRAGMENTS.plate_source(source, source.xf() * source.hull.c, Vector3.UP)
		source.set_meta("plate_backing_finish", finish)
	return plate_for(fx, finish.get("maps", [null, null, null]), faction, finish.get("detail", []),
		FRAGMENTS.inner_finish(source), true)


# ---------------------------------------------------------------- popped armour plates (issue 4188, LD-14 stage 1)

# The plates heavy breaches tear out of the live hulls (fx_breach.gd builds them from the hull's own triangles). One pool a
# battle, at most POP_SLOTS plates at a time, the oldest slot reused. It is a child of the effects node like any other effect,
# so the stage frees it with the battle (fx.gd encounter_nodes) and nothing here outlives it.
const POP_SLOTS := 8
const POP_LIFE := 5.5         # effect seconds, as long as a hit's other big plates
const POP_FADE := 0.8         # ... the last of them shrinking away
const POP_DRAG := 0.45
const POP_NAME := "fx_popped_plates"


class PlatePool extends Node3D:
	var fx
	var slots: Array[Dictionary] = []   # {mesh, born, at, dir, speed, axis, spin, basis}
	var next := 0   # the oldest slot, once all are made

	func throw(plate: Mesh, flight: Dictionary) -> MeshInstance3D:
		if slots.size() < POP_SLOTS:
			var node := MeshInstance3D.new()
			node.name = "plate%d" % slots.size()
			add_child(node)
			slots.append({"mesh": node})
			_set_slot(slots.size() - 1, plate, flight)
			return node
		var slot := next
		next = (next + 1) % POP_SLOTS
		_set_slot(slot, plate, flight)
		return slots[slot]["mesh"]

	func _set_slot(slot: int, plate: Mesh, flight: Dictionary) -> void:
		var node: MeshInstance3D = slots[slot]["mesh"]
		node.mesh = null   # drops the last plate's paint with its mesh
		node.mesh = plate
		node.visible = true
		flight["mesh"] = node
		slots[slot] = flight
		_pose(flight)
		set_process(true)

	func active() -> int:
		var n := 0
		for row in slots:
			if (row["mesh"] as MeshInstance3D).mesh != null:
				n += 1
		return n

	# Where every plate is at the effect clock's time: a hit pause or a slowed kill holds the plates with everything else.
	func advance() -> void:
		for row in slots:
			if (row["mesh"] as MeshInstance3D).mesh != null:
				_pose(row)
		if active() == 0:
			set_process(false)

	func _pose(row: Dictionary) -> void:
		var node: MeshInstance3D = row["mesh"]
		var age := maxf(0.0, float(fx.now) - float(row["born"]))
		if age >= POP_LIFE or bool(fx.closed):
			_empty(node)
			return
		var out: Vector3 = row["dir"] * (float(row["speed"]) * (1.0 - exp(-POP_DRAG * age)) / POP_DRAG)
		var size := 1.0 - smoothstep(POP_LIFE - POP_FADE, POP_LIFE, age)
		node.global_transform = Transform3D(Basis(row["axis"], float(row["spin"]) * age) * (row["basis"] as Basis) * maxf(size, 0.001),
			(row["at"] as Vector3) + out)

	func _empty(node: MeshInstance3D) -> void:
		node.visible = false
		node.mesh = null

	func clear() -> void:
		for row in slots:
			_empty(row["mesh"])
		set_process(false)

	func _process(_dt: float) -> void:
		advance()

	func _exit_tree() -> void:
		clear()


# This battle's pool, or null before its first plate.
static func popped(fx) -> PlatePool:
	var pool := fx.get_node_or_null(POP_NAME) as PlatePool
	return pool if pool != null and not pool.is_queued_for_deletion() else null


# Throw one plate off the ship: out along the breach's own normal, a little to one side, turning slowly as heavy plate does.
# Every number comes from the hole's seed, never from the battle's random stream. skins: the paint for each hull surface of the
# plate's mesh; the surface after them is the inner face, in the hull's own inside.
static func pop_plate(fx, s, plate: Dictionary, skins: Array) -> MeshInstance3D:
	if bool(fx.closed) or not fx.is_inside_tree(): return null
	var pool := popped(fx)
	if pool == null:
		pool = PlatePool.new()
		pool.name = POP_NAME
		pool.fx = fx
		fx.add_child(pool)
	var r := RandomNumberGenerator.new()
	r.seed = int(float(plate["seed"]) * 7919.0) + 4188
	var frame: Transform3D = s._dmg_root.global_transform
	var n: Vector3 = (frame.basis * (plate["n"] as Vector3)).normalized()
	var turn := r.randf() * TAU
	var side: Vector3 = (frame.basis * ((plate["t1"] as Vector3) * cos(turn) + (plate["t2"] as Vector3) * sin(turn))).normalized()
	var world_scale: float = frame.basis.get_scale().x
	# it goes over edge first: mostly about an axis lying in the plate, with a little of its own roll
	var spin := r.randf_range(0.9, 1.9) * (1.0 if r.randf() < 0.5 else -1.0) * (0.4 if fx.reduce_motion else 1.0)
	var node := pool.throw(plate["mesh"], {"born": fx.now, "at": frame * (plate["c"] as Vector3), "dir": (n + side * 0.28).normalized(),
		"speed": s.hull.L * world_scale * r.randf_range(0.16, 0.24), "axis": (n.cross(side) + n * 0.25).normalized(), "spin": spin,
		"basis": frame.basis})
	var faction := str(s.faction)
	for i in skins.size():
		node.set_surface_override_material(i, skins[i])
	# The inner face is the other plates' back (backing_material), read from the paint this plate tore from: no hull ray here.
	var inner: Dictionary = FRAGMENTS.inner_finish(s)
	var source: Material = skins[0].get_meta("fx_hull_source", null) if not skins.is_empty() else null
	var maps: Array = FRAGMENTS.finish_maps(source) if source is BaseMaterial3D else [null, null, null]
	node.set_surface_override_material(skins.size(), plate_for(fx, maps, faction, [], inner, true))
	# Like broken wrecks, torn plates keep the front fill without either ship rim light. The dead tag comes first so the
	# rim watcher (render/look_rim.gd _mark) reads it as a wreck and never adds a rim layer back at frame end (issue 4212).
	DEAD.tag(node)
	light_plate(node, faction, 0)
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() == "dummy":
		return node
	node.set_instance_shader_parameter(&"rim_col", Vector3.ZERO)
	node.set_instance_shader_parameter(&"surface_k", Vector3(0.0, float(inner.get("density", 0.0)), world_scale))
	node.set_instance_shader_parameter(&"glass", 1.0 if faction == "glasswrights" else 0.0)
	return node
