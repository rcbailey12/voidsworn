extends SceneTree
# Issue 4048 (Ryan, Dec 16 2026: Glasswright wounds "look very cheap and not coherent with the rest of the glasswright
# ship"): the Glasswright (ithar, Wounds V2 kind 4) wound reads as the ship's own blown glass.
#   1. fx_hull keeps stained-glass emission and clearcoat to the broken lip with an 11-ray crazed pearl web, preserves
#      DEATH_LIGHTS_APPLY verbatim for DEATH_GLASS_PIGMENT, dims prism rim on dead wrecks, gives the back face a glossy
#      pearl liner, and strips GLASS_COAT_LINE on sources with no CLEARCOAT.
#   2. _glass_mouth skips raised steel weld patches on glass and builds varied cleaved facets, bevelled crystal
#      splinters, and snapped canes with silver/gilt came collars and luminous filament cores, all under the skin and
#      clear of the central sightline across 256 randomized seeds.
#   3. HOLE keeps shards/canes/cames/seams unmuddied by section_colour with aa_cap 0.06; MARK draws connected forked
#      glass_star cracks with facet normal tilt, broken ring arcs, micro-glints, and no soot halo or metal trench.
#   4. INTERIOR and faction_looks.json warm glass cavities to ivory-pearl and gilt metallic frames; DAMAGE_PLUME keeps
#      core_power 0.0 with cold coolant contour shimmer (film + sheath_prism) aligned along the broken cane.
#   5. R2 (Order 18 look bench): on a double-walled curved glass shell (the inner wall 0.003 under, facing in) the cut
#      emits no PART_SKIN and nothing stands proud of the outer glass; outer cut edges keep a pane-deep PART_LIP
#      recessed along -n, and the metal factions keep their PART_SKIN.
#   6. R3 (Order 18B, Ryan: "the wound reads much brighter than the rest of the ship, so it looks odd"): the wound,
#      crack, craze, fracture-plane and interior rim pearls stay in the hull's own dim ivory range (no 0.78+ or 0.92+
#      snow-white albedo) and their self-emission stays a faint catch that cannot blow out over dark stained glass.
#   7. Issue 4402 (playtest 8, note_030, I8_37): a breach at a hull edge builds no wall, splinter or cane past the plating,
#      where they used to stand on the flat contact plane in open space; the side with hull under it keeps its collar.
# RULEBOOK 0.4 (R555, R556): a look number (a colour, roughness, opacity or glow level) fails nothing; _look prints it as
# a sheet warning to judge by eye. _check keeps the structure: branches and statements found and readable, valid
# colour ranges, the fx_breach dress bands, no flat pearl self-glow, and the other factions' values unchanged.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const GAS_BATCH := preload("res://fx/fx_gas_batch.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const SCORCH := preload("res://fx/layers/scorch.gd")

var failures := 0
var looks := 0
var world: Node3D
var fx: FX


func _init() -> void:
	GUARD.arm(self, "glasswright_wounds_4048_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  PASS " if ok else "  FAIL ") + message)
	if not ok:
		failures += 1


# RULEBOOK 0.4 (R555, R556): a look number fails nothing; outside its guide it is a sheet warning, judged by eye.
func _look(ok: bool, message: String) -> void:
	if ok:
		print("  PASS (look) " + message)
	else:
		looks += 1
		print("  WARN (look) " + message + "; judge it on the look sheet (RULEBOOK 0.4, R555)")


# The text of one shader branch: from its opening line to the first of the given end markers after it.
func _branch(code: String, open: String, close: String) -> String:
	var a := code.find(open)
	if a < 0:
		return ""
	var b := code.find(close, a + open.length())
	return code.substr(a, (b if b >= 0 else code.length()) - a)


func _check_hull() -> void:
	var coat := StandardMaterial3D.new()
	coat.clearcoat_enabled = true
	coat.emission_enabled = true
	coat.emission = Color(0.25, 0.85, 0.6)
	var dm := HULL.damage_material(coat, Transform3D.IDENTITY, {"count": 0}, 24.0)
	var code: String = dm.shader.code
	_check(not dm.shader.get_shader_uniform_list().is_empty(), "the hull damage shader still parses")
	var glass := _branch(code, "} else if (fx_v2 == 4) {", "} else {")
	_check(not glass.is_empty() and not glass.contains("fx_matte") and not glass.contains("CLEARCOAT *=")
		and not glass.contains("0.82") and glass.contains("CLEARCOAT = max(CLEARCOAT"),
		"fx_v2 4 has its own glass branch: no matte soot, no 0.82 roughness, the coat kept and raised at the lip")
	var keep := code.find("vec3 fx_glass_em = EMISSION;")
	var apply := code.find("EMISSION *= (1.0 - fx_soot) * clamp(fx_power, 0.0, 1.0) * fx_flick;")
	var restore := code.find("EMISSION = fx_glass_em * (1.0 - smoothstep(0.9, 1.0, fx_soot))")
	_check(keep >= 0 and apply > keep and restore > apply,
		"Glasswright stained-glass emission is restored after the verbatim soot multiply, kept up to the broken lip")
	_check(code.contains(DEATH.DEATH_LIGHTS_APPLY), "DEATH_LIGHTS_APPLY target stays verbatim in outer scope")
	var pmat := DEATH.power_material(dm.duplicate() as ShaderMaterial, false)
	var pcode: String = pmat.shader.code
	_check(pcode.contains("uniform bool death_glass_pigment = false;")
		and pcode.contains("if (death_glass_pigment && !fx_back_face)")
		and not pmat.shader.get_shader_uniform_list().is_empty(),
		"fx_death.power_material injects DEATH_GLASS_PIGMENT and parses cleanly")
	var craze_alb := RegEx.create_from_string("ALBEDO = mix\\(ALBEDO, vec3\\([0-9.]+, [0-9.]+, [0-9.]+\\), clamp\\(fx_gcraze \\* [0-9.]+ \\+ fx_lipband \\* [0-9.]+, 0.0, [0-9.]+\\) \\* \\(1.0 - fx_kept\\)\\);")
	_check(code.contains("fx_gcraze = max(fx_gcraze") and craze_alb.search(code) != null
		and code.contains("* (1.0 - fx_kept) * mix(0.15, 1.0, clamp(fx_power, 0.0, 1.0));"),
		"crazed ivory-pearl web replaces the char ring and scales grazing prism emission on dead unpowered wrecks")
	var back := _branch(code, "} else if (fx_v2 == 4) {\n\t\t// Issue 4048: inner face", "\n\t}\n}")
	var back_rough := RegEx.create_from_string("ROUGHNESS = mix\\(([0-9.]+), ([0-9.]+), opening\\);").search(back)
	_check(not back.is_empty() and back_rough != null
		and back.contains("fx_gw_bfr") and back.contains("mix(0.15, 1.0, clamp(fx_power, 0.0, 1.0))"),
		"fx_hull back-face liner gives broken blown glass a pearl inner sheen keyed on the opening")
	_look(back_rough != null and float(back_rough.get_string(2)) <= 0.22,
		"the back-face liner is glossy at the opening (roughness %s, guide 0.22)" % (back_rough.get_string(2) if back_rough != null else "missing"))
	# The soot fall-off a non-glass faction still uses is untouched.
	_check(code.contains("float fx_matte = max(fx_soot, fx_buckle * 0.75);"), "other factions keep their matte soot round a hole")
	# Coated materials keep GLASS_COAT_LINE; uncoated sources (including default EXTERIOR) drop it (issue 4979).
	var uncoat_dmg := HULL.damage_material(StandardMaterial3D.new(), Transform3D.IDENTITY, {"count": 0}, 24.0)
	_check(code.contains(HULL.GLASS_COAT_LINE) and not HULL.EXTERIOR.contains("CLEARCOAT")
		and not uncoat_dmg.shader.code.contains(HULL.GLASS_COAT_LINE),
		"the glass coat raise is written on coated sources and omitted on uncoated EXTERIOR")
	var plain_src := "shader_type spatial;\nvoid vertex() {}\nvoid fragment() { ALBEDO = vec3(0.5); ROUGHNESS = 0.4; METALLIC = 0.0; SPECULAR = 0.5; EMISSION = vec3(0.0); }\n"
	var plain_code := HULL._damage_code(plain_src)
	_check(not plain_code.contains(HULL.GLASS_COAT_LINE),
		"GLASS_COAT_LINE is stripped from hull sources that draw no CLEARCOAT")


func _box_slab() -> HULL:
	var bm := BoxMesh.new()
	bm.size = Vector3(24, 6, 8)
	var arr: Array = bm.get_mesh_arrays()
	var faces := PackedVector3Array()
	for i in (arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
		faces.append((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)[i])
	var slab = HULL.new()
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	slab.tm = tm
	slab.L = 24.0
	return slab


# Issue 4134: the corners the glass collar walks: the outline table's own, less any two closer than the walk keeps apart.
func _corners(e: BREACH.Ent) -> int:
	var n := 0
	for j in e.rim.size():
		n += 1 if e.rim[j].distance_to(e.rim[(j + 1) % e.rim.size()]) > e.R * 0.05 else 0
	return n


func _check_mouth() -> void:
	var slab := _box_slab()
	# 1. Verify S_PATCH skips raised weld plate geometry on glass (wound_kind == 2) while metal keeps it.
	var bm := BoxMesh.new()
	bm.size = Vector3(24, 6, 8)
	var patch_ent := BREACH.surface(Vector3(0, 3, 0), Vector3.UP, 1.2, 13.0, BREACH.S_PATCH)
	var glass_patch := BREACH.compute({"surfs": [{"arrays": bm.get_mesh_arrays(), "xf": Transform3D.IDENTITY,
		"aabb": bm.get_aabb(), "mid": 0, "n": 1, "fmt": 0, "mat": StandardMaterial3D.new(), "interior": false, "authored": true}],
		"ents": [patch_ent], "q": 0.002, "cell": 1.0, "hull": slab, "wound_kind": 2, "mesh_on_worker": false})
	var metal_patch := BREACH.compute({"surfs": [{"arrays": bm.get_mesh_arrays(), "xf": Transform3D.IDENTITY,
		"aabb": bm.get_aabb(), "mid": 0, "n": 1, "fmt": 0, "mat": StandardMaterial3D.new(), "interior": false, "authored": true}],
		"ents": [patch_ent], "q": 0.002, "cell": 1.0, "hull": slab, "wound_kind": 0, "mesh_on_worker": false})
	_check((glass_patch["parts"][0] as BREACH.Part).pos.is_empty()
		and not (metal_patch["parts"][0] as BREACH.Part).pos.is_empty(),
		"S_PATCH skips raised steel weld plates on glass (wound_kind 2) while keeping them on metal")

	# 2. Verify 256 randomized Glasswright breach seeds stay below plating, clear of centre, and carry all new features.
	var seeds_ok := 0
	var any_cane := 0
	var any_came := 0
	var bad_seeds: Array[int] = []
	for sd in range(1, 257):
		var e = BREACH.place_hole(slab, Vector3(0, 3, 0), Vector3.UP, 1.0, float(sd), "glasswrights")
		if e.panes.is_empty():
			bad_seeds.append(sd)
			continue
		var pt = BREACH.Part.new()
		var r := RandomNumberGenerator.new()
		r.seed = sd
		BREACH.dress(slab, pt, e, r)
		var normals := {}
		var shard_tris := 0
		var cane_tris := 0
		var came_tris := 0
		var seam_upper := 0
		var seam_lower := 0
		var radii := [0.0, 0.0]
		var below := true
		var clear := true
		var depth: float = minf(e.cut * 0.88, e.R * 0.9)
		for k in range(0, pt.pos.size(), 3):
			var a: Vector3 = pt.pos[k]
			var b: Vector3 = pt.pos[k + 1]
			var c: Vector3 = pt.pos[k + 2]
			var col: Color = pt.col[k]
			for v in [a, b, c]:
				below = below and (v - e.c).dot(e.n) <= 1e-3 and Vector2(v.x - e.c.x, v.z - e.c.z).length() <= e.R * 1.6
			if is_equal_approx(col.b, BREACH.GLASS_SEAM):
				var d: Vector3 = (a + b + c) / 3.0 - e.c
				var down: float = -d.dot(e.n)
				var rr: float = (d + e.n * down).length() / e.R
				if down < depth * 0.75:
					seam_upper += 1
					radii[0] += rr
				else:
					seam_lower += 1
					radii[1] += rr
			elif is_equal_approx(col.b, 0.75) and is_equal_approx(col.r, BREACH.PART_LIP):
				shard_tris += 1
			elif is_equal_approx(col.b, BREACH.GLASS_CANE):
				cane_tris += 1
			elif is_equal_approx(col.b, BREACH.GLASS_CAME):
				came_tris += 1
			elif col.b == 0.0:
				var nm: Vector3 = pt.nrm[k]
				normals[Vector3i(roundi(nm.x * 12.0), roundi(nm.y * 12.0), roundi(nm.z * 12.0))] = true
			for direction in [Vector3.ZERO, e.t1, -e.t1, e.t2, -e.t2]:
				var centre: Vector3 = e.c + direction * e.R * 0.22
				clear = clear and Geometry3D.segment_intersects_triangle(centre + e.n * e.R, centre - e.n * e.cut, a, b, c) == null
		if cane_tris > 0:
			any_cane += 1
		if came_tris > 0:
			any_came += 1
		# Issue 4134: the collar walks the outline table's corners (it was two samples to each side of an even polygon)
		var corners := _corners(e)
		var varied: bool = normals.size() >= corners * 3
		var bands_ok: bool = seam_upper >= corners and seam_lower >= corners \
			and radii[0] / maxf(seam_upper, 1) > radii[1] / maxf(seam_lower, 1) + 0.17
		var cane_collar_match: bool = (cane_tris == 0 and came_tris == 0) or (cane_tris == came_tris * 2)
		var ok: bool = varied and shard_tris >= corners * 12 and bands_ok and cane_collar_match and below and clear
		if ok:
			seeds_ok += 1
		else:
			bad_seeds.append(sd)
	_check(seeds_ok == 256 and any_cane >= 200 and any_came == any_cane,
		"_glass_mouth passes all 256 randomized seeds below plating and clear of centre (%d/256 ok, %d with cane+collar, bad=%s)"
		% [seeds_ok, any_cane, str(bad_seeds.slice(0, 6))])

	# 3. Verify curved convex plating (radius 2*R cylinder): zero vertices protrude above the curved skin.
	var cyl := CylinderMesh.new()
	cyl.top_radius = 2.0
	cyl.bottom_radius = 2.0
	cyl.height = 10.0
	cyl.radial_segments = 64
	cyl.rings = 4
	var c_arr: Array = cyl.get_mesh_arrays()
	var c_faces := PackedVector3Array()
	var rot := Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, -2.0, 0))
	for idx in (c_arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
		c_faces.append(rot * (c_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)[idx])
	var curved = HULL.new()
	var c_tm := TriangleMesh.new()
	c_tm.create_from_faces(c_faces)
	curved.tm = c_tm
	curved.L = 10.0
	var curved_ok := true
	var curved_protrusions := 0
	var curved_tested := 0
	var curved_bad_tris := 0
	var curved_bad_nrm := 0
	var curved_bad_seam := 0
	var curved_seeds: Array[int] = []
	for sd in range(1, 33):
		curved_seeds.append(sd)
	curved_seeds.append(519)
	for sd in curved_seeds:
		var ce = BREACH.place_hole(curved, Vector3(0, 0, 0), Vector3.UP, 1.0, float(sd), "glasswrights")
		if ce.panes.is_empty():
			curved_ok = false
			continue
		var cpt := BREACH.Part.new()
		var cr := RandomNumberGenerator.new()
		cr.seed = sd + 500
		BREACH.dress(curved, cpt, ce, cr)
		if cpt.pos.size() < 300:
			curved_ok = false
		curved_tested += 1
		for v in cpt.pos:
			var radial_y := sqrt(maxf(0.0, 4.0 - v.z * v.z)) - 2.0
			if v.y > radial_y + 1e-3:
				curved_ok = false
				curved_protrusions += 1
		for k in range(0, cpt.pos.size(), 3):
			var p0: Vector3 = cpt.pos[k]
			var p1: Vector3 = cpt.pos[k + 1]
			var p2: Vector3 = cpt.pos[k + 2]
			var cw := (p2 - p0).cross(p1 - p0)
			if cw.length_squared() <= 1e-12:
				curved_bad_tris += 1
				curved_ok = false
				continue
			var nrm: Vector3 = cpt.nrm[k]
			if cw.dot(nrm) <= 0.0:
				curved_bad_nrm += 1
				curved_ok = false
			if is_equal_approx(cpt.col[k].b, BREACH.GLASS_SEAM):
				var open_dir: Vector3 = ce.c + ce.n * ce.R - (p0 + p1 + p2) / 3.0
				if cw.dot(open_dir) <= 0.0 or nrm.dot(open_dir) <= 0.0:
					curved_bad_seam += 1
					curved_ok = false
	_check(curved_ok and curved_tested == curved_seeds.size(),
		"curved convex plating (radius 2R): %d/%d populated mouths (incl. seed 519), zero protrusions (%d), nonzero tris (%d bad), nrm-winding (%d bad), seam-opening (%d bad)"
		% [curved_tested, curved_seeds.size(), curved_protrusions, curved_bad_tris, curved_bad_nrm, curved_bad_seam])

	for fac in ["chorus", "eclipse"]:
		for thin in [false, true]:
			var wound := BREACH.place_hole(curved, Vector3.ZERO, Vector3.UP, 1.0, 17.0, fac)
			wound.thin_shear = thin
			var dressing := BREACH.Part.new()
			var rng := RandomNumberGenerator.new()
			rng.seed = 4257
			BREACH.dress(curved, dressing, wound, rng)
			var inside := not dressing.pos.is_empty()
			for i in dressing.pos.size():
				var v := dressing.pos[i]
				inside = inside and v.y <= sqrt(maxf(0.0, 4.0 - v.z * v.z)) - 2.0 + 0.001
				if thin:
					inside = inside and is_equal_approx(dressing.col[i].b, 0.5 if fac == "chorus" else 1.0)
			_check(inside, "%s dressing follows curved skin with faction backing (thin=%s)" % [fac, thin])
	_check(SH.HOLE.contains("if (wound_v2 == 3) {\n\t\t\tmetal = 0.0;\n\t\t\trough = max(rough, 0.42);"),
		"Chorus dressing stays nonmetallic and rough across all part tags")

	# 4. Verify thin-chip backing strips keep 0.25 (distinct from GLASS_CAME 0.45) and stay between outer & inner faces of a curved 2R shell (thickness 0.30).
	var thin_e = BREACH.place_hole(slab, Vector3(0, 3, 0), Vector3.UP, 1.0, 17.0, "glasswrights")
	thin_e.thin_shear = true
	var thin_pt := BREACH.Part.new()
	var tr := RandomNumberGenerator.new()
	tr.seed = 17
	BREACH.dress(slab, thin_pt, thin_e, tr)
	var thin_has_backing: bool = not thin_pt.col.is_empty()
	var thin_no_came := true
	for col in thin_pt.col:
		thin_no_came = thin_no_came and is_equal_approx(col.b, 0.25) and not (col.b > 0.42 and col.b < 0.48)
	var cthin = BREACH.place_hole(curved, Vector3(0, 0, 0), Vector3.UP, 1.0, 17.0, "glasswrights")
	cthin.thin_shear = true
	cthin.th = 0.3
	cthin.cut = 0.3
	var cthin_pt := BREACH.Part.new()
	var ctr := RandomNumberGenerator.new()
	ctr.seed = 17
	BREACH.dress(curved, cthin_pt, cthin, ctr)
	var cthin_outer_bad := 0
	var cthin_inner_bad := 0
	for v in cthin_pt.pos:
		var r_shell := Vector2(v.z, v.y + 2.0).length()
		if r_shell >= 2.0 - 1e-3:
			cthin_outer_bad += 1
		if r_shell <= 1.7 + 1e-3:
			cthin_inner_bad += 1
	_check(thin_has_backing and thin_no_came and not cthin_pt.pos.is_empty() and cthin_outer_bad == 0 and cthin_inner_bad == 0,
		"thin-chip backing strips use 0.25 (never GLASS_CAME 0.45) and stay strictly inside curved 2R shell [1.7, 2.0] (outer_bad=%d, inner_bad=%d)" % [cthin_outer_bad, cthin_inner_bad])


# Issue 4402: breaches whose outline runs past the slab's long edge (z = 4). The slab's own bounds say where the hull is, so
# this never leans on the _skin_top ray the collar itself uses.
func _check_edge() -> void:
	var slab := _box_slab()
	var half := Vector2(12.0, 4.0)
	var mouths := 0
	var past := 0
	var hanging := {"wall": 0, "splinter": 0, "cane": 0}
	var worst := 0.0
	var tips_off := 0
	var stripped := 0
	var proud := 0
	var broken := 0
	for z in [3.0, 3.2, 3.8]:
		for sd in range(1, 25):
			var e = BREACH.place_hole(slab, Vector3(0, 3, z), Vector3.UP, 1.0, float(sd), "glasswrights")
			if e.panes.is_empty() or e.thin_shear:
				continue
			mouths += 1
			var off := 0
			for q in e.rim:
				off += 1 if absf((e.c + e.t1 * q.x + e.t2 * q.y).z) > half.y else 0
			past += 1 if off > 0 else 0
			var pt := BREACH.Part.new()
			var r := RandomNumberGenerator.new()
			r.seed = sd
			var ends: Array = BREACH.dress(slab, pt, e, r)
			var inboard := {"wall": 0, "splinter": 0}
			for i in pt.pos.size():
				var v: Vector3 = pt.pos[i]
				var b: float = pt.col[i].b
				# the came collar is part of a cane; its jewel core has the wall's seam colour, so it counts as wall here
				var kind := "wall"
				if is_equal_approx(b, 0.75):
					kind = "splinter"
				elif is_equal_approx(b, BREACH.GLASS_CANE) or is_equal_approx(b, BREACH.GLASS_CAME):
					kind = "cane"
				var over := maxf(absf(v.x) - half.x, absf(v.z) - half.y)
				if over > 1e-4:
					hanging[kind] += 1
					worst = maxf(worst, over / e.R)
				elif inboard.has(kind):
					inboard[kind] += 1
				proud += 1 if v.y > 3.0 + 1e-3 else 0
				# the missing-roof answer is an infinite point; it must stop a piece, never reach the mesh
				broken += 0 if v.is_finite() and pt.nrm[i].is_finite() else 1
			for tip in ends:
				broken += 0 if (tip[0] as Vector3).is_finite() and (tip[1] as Vector3).is_finite() else 1
				tips_off += 1 if absf((tip[0] as Vector3).z) > half.y + 1e-4 else 0
			# skipping the bare side must not strip the mouth: at least three whole wall panes (five bands of six or more
			# corners each) and three splinters (36 corners each) stay
			stripped += 1 if inboard["wall"] < 3 * 5 * 6 or inboard["splinter"] < 3 * 36 else 0
	_check(mouths == 72 and past >= 60, "edge fixture: %d/%d Glasswright mouths reach past the hull edge" % [past, mouths])
	_check(hanging["wall"] == 0 and hanging["splinter"] == 0 and hanging["cane"] == 0 and tips_off == 0,
		"no Glasswright collar vertex hangs past the hull edge (wall %d, splinter %d, cane %d, spark tips %d, furthest %.2f R)"
		% [hanging["wall"], hanging["splinter"], hanging["cane"], tips_off, worst])
	_check(stripped == 0 and proud == 0 and broken == 0,
		"an edge breach keeps its collar where there is hull (%d stripped), under the skin (%d proud) and finite (%d not)"
		% [stripped, proud, broken])
	# With no hull to ask, everything counts as roofed: the same collar a wide flat plate gets.
	var ce = BREACH.place_hole(slab, Vector3(0, 3, 0), Vector3.UP, 1.0, 11.0, "glasswrights")
	var counts: Array[int] = []
	for h in [slab, null]:
		var pt := BREACH.Part.new()
		var r := RandomNumberGenerator.new()
		r.seed = 11
		BREACH.dress(h, pt, ce, r)
		counts.append(pt.pos.size())
	_check(counts[0] > 0 and counts[0] == counts[1], "a null hull counts as roofed and keeps the whole collar %s" % str(counts))


# Issue 4402 R3 (Astra on PR 4403): a slot narrower than a cane. Its outer rings can stand on both sides while the middle
# of its broken end, which is averaged from them and never sunk, spans the gap. A straight hull edge cannot show this.
# [slot width, slot centre x, seed for the placement and the dressing]: nine of the ten failures in 1,280 slots. The tenth
# also loses a whole pane, which moves its random draws, so the whole slab cannot show where its cane was.
const SLOTS := [[0.01, -0.6, 35], [0.01, -0.3, 18], [0.01, -0.3, 43], [0.01, 0.0, 47], [0.01, 0.3, 13],
	[0.01, 0.3, 19], [0.01, 0.3, 58], [0.02, -0.3, 43], [0.02, 0.0, 47]]


# The slab from three boxes, open right through between x0 and x1 from z = 0.45 out to its long edge.
func _slotted_slab(x0: float, x1: float) -> HULL:
	var faces := PackedVector3Array()
	for span in [[Vector3(-12, -3, -4), Vector3(x0, 3, 4)], [Vector3(x1, -3, -4), Vector3(12, 3, 4)],
			[Vector3(x0, -3, -4), Vector3(x1, 3, 0.45)]]:
		var bm := BoxMesh.new()
		bm.size = span[1] - span[0]
		for v in bm.get_faces():
			faces.append(v + (span[0] + span[1]) * 0.5)
	var hull = HULL.new()
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	hull.tm = tm
	hull.L = 24.0
	return hull


func _check_slot() -> void:
	var slab := _box_slab()
	var aimed := 0
	var over := 0
	var bare := 0
	for spec in SLOTS:
		var x0: float = spec[1] - spec[0] * 0.5
		var x1: float = spec[1] + spec[0] * 0.5
		var slotted := _slotted_slab(x0, x1)
		var e = BREACH.place_hole(slotted, Vector3(0, 3, 0), Vector3.UP, 1.0, float(spec[2]), "glasswrights")
		if e.panes.is_empty() or e.thin_shear:
			continue
		# the same wound on the whole slab, then on the slotted one: the first proves a cane really lies over this slot
		var cane_there := false
		for hull in [slab, slotted]:
			var pt := BREACH.Part.new()
			var r := RandomNumberGenerator.new()
			r.seed = int(spec[2])
			BREACH.dress(hull, pt, e, r)
			for i in pt.pos.size():
				var v: Vector3 = pt.pos[i]
				if v.x <= x0 + 1e-5 or v.x >= x1 - 1e-5 or v.z <= 0.45 + 1e-5:
					continue
				if hull == slab:
					cane_there = cane_there or is_equal_approx(pt.col[i].b, BREACH.GLASS_CANE)
				else:
					over += 1
			bare += 1 if pt.pos.is_empty() else 0
		aimed += 1 if cane_there else 0
	_check(aimed == SLOTS.size() and bare == 0, "slot fixture: %d/%d slots lie under a cane, and every mouth keeps glass (%d bare)" % [aimed, SLOTS.size(), bare])
	_check(over == 0, "no cane spans a slot in the hull narrower than itself (%d vertices over open space)" % over)


# One wall of a curved glass shell: a cylinder along x (radius r) whose top runs through the origin, as the arrays a hull
# surface hands the cut. inward: the inner wall, normals facing in and winding flipped to match.
func _shell_wall(r: float, inward: bool) -> Array:
	var cyl := CylinderMesh.new()
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = 1.0
	cyl.radial_segments = 64
	cyl.rings = 4
	var arr: Array = cyl.get_mesh_arrays()
	var rot := Basis(Vector3.FORWARD, PI * 0.5)
	var off := Vector3(0, -SHELL_R, 0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var tg: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
	for i in v.size():
		v[i] = rot * v[i] + off
		nm[i] = rot * nm[i] * (-1.0 if inward else 1.0)
		var t := rot * Vector3(tg[i * 4], tg[i * 4 + 1], tg[i * 4 + 2])
		tg[i * 4] = t.x
		tg[i * 4 + 1] = t.y
		tg[i * 4 + 2] = t.z
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if inward:
		for k in range(0, idx.size(), 3):
			var s := idx[k + 1]
			idx[k + 1] = idx[k + 2]
			idx[k + 2] = s
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nm
	arr[Mesh.ARRAY_TANGENT] = tg
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


func _faces_of(arr: Array) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in (arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
		faces.append(v[i])
	return faces


func _surf_of(arr: Array) -> Dictionary:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var box := AABB(v[0], Vector3.ZERO)
	for p in v:
		box = box.expand(p)
	return {"arrays": arr, "xf": Transform3D.IDENTITY, "aabb": box, "mid": 0, "n": 2, "fmt": 0,
		"mat": StandardMaterial3D.new(), "interior": false, "authored": true}


# Height of the outer glass skin under x, z along the wound axis (UP), from the outer wall alone. Jittered by a hair so
# a ray dropped exactly down a facet seam still meets the skin; -INF past the shell's silhouette.
func _outer_top(outer: TriangleMesh, p: Vector3) -> float:
	var top := -INF
	for dz in [0.0, 1e-5, -1e-5]:
		var hit: Dictionary = outer.intersect_ray(Vector3(p.x, 1.0, p.z + dz), Vector3.DOWN)
		if not hit.is_empty():
			top = maxf(top, (hit["position"] as Vector3).y)
	return top


const SHELL_R := 0.3        # curved outer glass wall (a pontoon or rib, in GLB units like the real hulls)
const SHELL_GAP := 0.003    # the inner wall under it, facing in (I15_11: 2.7 mm under the dorsal, I8_37: 7.7 mm)
const PROUD_TOL := 0.0005


func _check_double_wall() -> void:
	# Issue 4048 R2 (Order 18 look bench, I15_11 stage 2 and 4, I8_37 heavy): real Glasswright hulls are double-walled.
	# PART_SKIN pushed the inward-facing inner wall a plate's thickness OUT through the stained glass, and the inner wall's
	# cut edges extruded PART_LIP out through it too: an opaque grey doughnut to 1.6 R on every breach.
	var outer_arr := _shell_wall(SHELL_R, false)
	var inner_arr := _shell_wall(SHELL_R - SHELL_GAP, true)
	var faces := _faces_of(outer_arr)
	faces.append_array(_faces_of(inner_arr))
	var shell = HULL.new()
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	shell.tm = tm
	shell.L = 1.0
	var outer := TriangleMesh.new()
	outer.create_from_faces(_faces_of(outer_arr))
	var job_of := func(e) -> Dictionary:
		return {"surfs": [_surf_of(outer_arr), _surf_of(inner_arr)], "ents": [e], "q": shell.L * 2e-4, "cell": shell.L / 16.0,
			"ovl": shell.L * 0.0006, "hull": shell, "wound_kind": int(LOOK.of(str(e.get_meta("faction"))).get("wound_kind", 0)),
			"mesh_on_worker": false}
	var seeds := [3, 7, 11, 19, 23, 42]
	var holes := 0
	var skin_tris := 0
	var proud := 0
	var lip_total := 0
	var lip_min := 1 << 30
	var lip_bad_axis := 0
	var lip_inner := 0
	var lip_proud := 0
	var lip_bad_area := 0
	var lip_bad_nrm := 0
	var lip_bad_wind := 0
	var deep := true
	for sd in seeds:
		var e = BREACH.place_hole(shell, Vector3.ZERO, Vector3.UP, 0.04, float(sd), "glasswrights")
		e.set_meta("faction", "glasswrights")
		if not e.has_cut() or e.thin_shear or e.panes.is_empty():
			continue
		holes += 1
		# the cut reaches through both walls, as on the real hulls
		deep = deep and e.cut > SHELL_GAP * 4.0 and e.th > SHELL_GAP * 2.0
		var res: Dictionary = BREACH.compute(job_of.call(e))
		var pt: BREACH.Part = res["parts"][0]
		# The mouth dressing is appended last; replay it to split it from the surface pass and the cut edge before it.
		var dpt := BREACH.Part.new()
		var r := RandomNumberGenerator.new()
		r.seed = int(e.seed_v * 1000.0) + 5
		BREACH.dress(shell, dpt, e, r)
		var n_tri: int = pt.pos.size() / 3
		var n_edge: int = n_tri - dpt.pos.size() / 3
		var gth: float = minf(e.th * 0.45, e.R * 0.08)
		var lips := 0
		var lip_idxs: PackedInt32Array = PackedInt32Array()
		for k in n_tri:
			var col: Color = pt.col[k * 3]
			if is_equal_approx(col.r, BREACH.PART_SKIN):
				skin_tris += 1
			var tri_proud := false
			for j in 3:
				var v: Vector3 = pt.pos[k * 3 + j]
				if v.y > _outer_top(outer, v) + PROUD_TOL:
					tri_proud = true
			if tri_proud:
				proud += 1
			if k >= n_edge or not is_equal_approx(col.r, BREACH.PART_LIP):
				continue
			lips += 1
			lip_idxs.append(k)
			lip_proud += 1 if tri_proud else 0
			var p0: Vector3 = pt.pos[k * 3]
			var p1: Vector3 = pt.pos[k * 3 + 1]
			var p2: Vector3 = pt.pos[k * 3 + 2]
			var cr: Vector3 = (p1 - p0).cross(p2 - p0)
			if cr.length() * 0.5 <= 1e-10:
				lip_bad_area += 1
			var n0: Vector3 = pt.nrm[k * 3]
			var n1: Vector3 = pt.nrm[k * 3 + 1]
			var n2: Vector3 = pt.nrm[k * 3 + 2]
			if not n0.is_finite() or absf(n0.length() - 1.0) > 1e-4 or n0.distance_to(n1) > 1e-4 or n0.distance_to(n2) > 1e-4:
				lip_bad_nrm += 1
			# Godot front faces wind clockwise: (p1 - p0).cross(p2 - p0) points opposite vertex normal n0.
			if cr.dot(n0) >= 0.0:
				lip_bad_wind += 1
			# a kept lip drops straight in along the wound axis by one glass pane, from the outer skin
			var axis_ok := false
			var top := -INF
			var top_v := Vector3.ZERO
			for j in 3:
				var p: Vector3 = pt.pos[k * 3 + j]
				if p.y > top:
					top = p.y
					top_v = p
				for j2 in 3:
					axis_ok = axis_ok or (p - pt.pos[k * 3 + j2] - e.n * gth).length() < 1e-6
			if not axis_ok:
				lip_bad_axis += 1
			if _outer_top(outer, top_v) - top > SHELL_GAP * 0.5:
				lip_inner += 1
		if lip_idxs.size() % 4 != 0:
			lip_bad_wind += 1
		else:
			for gi in range(0, lip_idxs.size(), 4):
				for sub in 2:
					var k_f0: int = lip_idxs[gi + sub]
					var k_b0: int = lip_idxs[gi + 2 + sub]
					var nf: Vector3 = pt.nrm[k_f0 * 3]
					var nb: Vector3 = pt.nrm[k_b0 * 3]
					var cf: Vector3 = (pt.pos[k_f0 * 3 + 1] - pt.pos[k_f0 * 3]).cross(pt.pos[k_f0 * 3 + 2] - pt.pos[k_f0 * 3])
					var cb: Vector3 = (pt.pos[k_b0 * 3 + 1] - pt.pos[k_b0 * 3]).cross(pt.pos[k_b0 * 3 + 2] - pt.pos[k_b0 * 3])
					if (nf + nb).length() > 1e-4 or cf.dot(cb) >= 0.0:
						lip_bad_wind += 1
		lip_total += lips
		lip_min = mini(lip_min, lips)
	_check(holes == seeds.size() and deep, "double-walled curved glass shell: %d/%d deep glass cutouts through both walls" % [holes, seeds.size()])
	_check(skin_tris == 0, "Glasswright glass emits no PART_SKIN backing on a double-walled shell (%d tris)" % skin_tris)
	_check(proud == 0, "no HOLE-mesh triangle (cut lip, mouth, canes, splinters) stands proud of the outer glass along the wound axis (%d proud)" % proud)
	_check(lip_min >= 16 and lip_bad_axis == 0 and lip_inner == 0 and lip_proud == 0
		and lip_bad_area == 0 and lip_bad_nrm == 0 and lip_bad_wind == 0,
		"outer cut edges keep a PART_LIP pane (%d total, fewest %d per hole) recessed along -n (%d off-axis), none hung from the inner wall (%d) or proud (%d), with nonzero area (%d), finite unit normals (%d) and opposite winding (%d)"
		% [lip_total, lip_min, lip_bad_axis, lip_inner, lip_proud, lip_bad_area, lip_bad_nrm, lip_bad_wind])
	# Vertical cut edge strictly parallel to E.n with outward-smoothed normals must be skipped (zero collapsed lip quads).
	var ev = BREACH.place_hole(shell, Vector3.ZERO, Vector3.UP, 0.04, 7.0, "glasswrights")
	ev.set_meta("faction", "glasswrights")
	ev.buckle = 0.0
	ev.tess = 0.0
	var va := []
	va.resize(Mesh.ARRAY_MAX)
	# Shared vertical edge (x=0.04, y=0.0..-0.015, z=0) parallel to E.n=UP; tri 0 centroid inside hole, tri 1 outside.
	va[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0.04, 0.0, 0.0), Vector3(0.04, -0.015, 0.0), Vector3(0.0, -0.005, 0.0), Vector3(0.08, -0.005, 0.0)])
	va[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	va[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 3, 1])
	var vam := ArrayMesh.new()
	vam.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, va)
	var vres: Dictionary = BREACH.compute({
		"surfs": [{"arrays": va, "xf": Transform3D.IDENTITY, "aabb": vam.get_aabb(),
			"mid": 99, "n": 1, "fmt": vam.surface_get_format(0), "mat": null, "authored": true}],
		"ents": [ev], "q": 0.0005, "cell": 0.04, "ovl": 0.001, "hull": shell, "wound_kind": 2,
		"mesh_on_worker": false})
	var vpt: BREACH.Part = vres["parts"][0]
	var v_dpt := BREACH.Part.new()
	var vr := RandomNumberGenerator.new()
	vr.seed = int(ev.seed_v * 1000.0) + 5
	BREACH.dress(shell, v_dpt, ev, vr)
	var v_edge_tris: int = vpt.pos.size() / 3 - v_dpt.pos.size() / 3
	_check(v_edge_tris == 0, "vertical cut edge parallel to E.n emits 0 collapsed PART_LIP triangles (%d)" % v_edge_tris)
	# Zero regression for the metal factions: the same shell still gets their PART_SKIN backing.
	for fac in ["meridian", "sunward"]:
		var em = BREACH.place_hole(shell, Vector3.ZERO, Vector3.UP, 0.04, 7.0, fac)
		em.set_meta("faction", fac)
		var mres: Dictionary = BREACH.compute(job_of.call(em))
		var mskin := 0
		for col in (mres["parts"][0] as BREACH.Part).col:
			if is_equal_approx(col.r, BREACH.PART_SKIN):
				mskin += 1
		_check(em.has_cut() and mskin > 0, "%s keeps its PART_SKIN backing on the same shell (%d verts)" % [fac, mskin])


func _check_shaders() -> void:
	# 1. HOLE shader: vitreous finish, came collar, non-muddying wall guard, style 14 gate, aa_cap 0.06.
	var hole_sh := Shader.new()
	hole_sh.code = SH.HOLE
	_check(hole_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "HOLE shader parses cleanly")
	var hole_patched := Shader.new()
	hole_patched.code = SCORCH.patch_fx(SH.HOLE)
	_check(hole_patched.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "scorch-patched HOLE shader parses cleanly")
	var hole := _branch(SH.HOLE, "// Issue 4048 (Ryan, Dec 16 2026: \"very cheap", "em_hdr = vec3(0.0);")
	var roughs: Array[float] = []
	for m in RegEx.create_from_string("rough = ([0-9.]+);").search_all(hole):
		roughs.append(float(m.get_string(1)))
	var mm := RegEx.create_from_string("rough = mix\\(([0-9.]+), ([0-9.]+), vC.g\\);").search(hole)
	var came_metal := RegEx.create_from_string("if \\(came\\) \\{[^}]*metal = ([0-9.]+);").search(hole)
	_check(not hole.is_empty() and roughs.size() >= 5 and mm != null and hole.contains("vec3 pearl = vec3(")
		and hole.contains("bool came = dress > 0.42 && dress < 0.48;") and came_metal != null and float(came_metal.get_string(1)) > 0.0
		and hole.contains("bool cane = dress > 0.35 && dress < 0.4;") and hole.contains("gfres"),
		"HOLE glass: a pearl, metal came collars on the GLASS_CAME band, canes on the GLASS_CANE band, Fresnel prism facets")
	var vitreous: bool = mm != null and float(mm.get_string(1)) <= 0.22 and float(mm.get_string(2)) >= 0.06 and not hole.contains(": 0.65;")
	for r in roughs:
		vitreous = vitreous and r <= 0.22
	_look(vitreous, "HOLE glass stays vitreous, roughness 0.06 to 0.22 %s, never 0.65 grey plastic" % str(roughs))
	var wall_mix := RegEx.create_from_string("if \\(gw_wall\\) \\{\\s*base = mix\\(base, layers, ([0-9.]+)\\);\\s*ao \\*= mix\\(([0-9.]+), 1.0, finish.x\\);").search(SH.HOLE)
	_check(SH.HOLE.contains("bool gw_wall = (dress < 0.20 || (dress > 0.22 && dress < 0.28)) && part <= 0.95;")
		and wall_mix != null and float(wall_mix.get_string(1)) <= 1.0 and float(wall_mix.get_string(2)) <= 1.0
		and SH.HOLE.contains("if (style == 14 && wound_v2 != 4)")
		and SH.HOLE.contains("float aa_cap = wound_v2 == 4 ? 0.06 : 0.25;"),
		"HOLE keeps glass parts off the 78%% mud overwrite, blends section depth onto recessed walls only, gates style 14, and uses aa_cap 0.06")
	_look(wall_mix != null and float(wall_mix.get_string(1)) >= 0.5,
		"recessed cavity walls take most of the section depth shadow (blend %s, guide 0.5)" % (wall_mix.get_string(1) if wall_mix != null else "missing"))

	# 2. MARK shader: connected glass_star, facet tilt, arcs, micro-glints, halo/trench/patch skips, vitreous finish.
	var mark_sh := Shader.new()
	mark_sh.code = SH.MARK
	_check(mark_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "MARK shader parses cleanly")
	var mark_patched := Shader.new()
	mark_patched.code = SCORCH.patch_fx(SH.MARK)
	_check(mark_patched.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "scorch-patched MARK shader parses cleanly")
	var mark := _branch(SH.MARK, "if (wound_v2 == 4 && style != 16 && style != 17 && style != 18) {", "} else if (null_fallback) {")
	_check(SH.MARK.contains("float glass_star(vec2 q, float seed, float px)")
		and not mark.is_empty() and not mark.contains("float gone =") and not mark.contains("v2_rim_metal * 0.55")
		and mark.contains("glass_star(q / R, seed, px)") and mark.contains("vec2 vc = v2cells(q / R * 3.0 + seed);")
		and mark.contains("vec3 view_tilt =") and mark.contains("float arc =") and mark.contains("float glint ="),
		"MARK glass: connected glass_star, facet normal tilt, broken ring arcs, micro-glints, zero grey gone discs")
	_check(SH.MARK.contains("if (H > 0.05 && !null_fallback && !(wound_v2 == 4 && style != 16 && style != 17 && style != 18))")
		and SH.MARK.contains("if (style == 15 && wound_v2 != 4)")
		and SH.MARK.contains("if (style == 14 && wound_v2 != 4)")
		and SH.MARK.contains("if (wound_v2 == 4 && style != 16 && style != 17 && style != 18) {\n\t\t// Issue 4048:")
		and SH.MARK.contains("METALLIC = 0.0;\n\t\tSPECULAR = 0.65;"),
		"MARK glass skips ordinary soot halos, metal trenches and steel weld patches while preserving style 16/17/18 halos and vitreous finish")

	# 3. INTERIOR shader and faction_looks.json: warm ivory-pearl roles, gilt metallic frames, glass polish, Fresnel rim.
	var int_sh := Shader.new()
	int_sh.code = SH.INTERIOR
	_check(int_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "INTERIOR shader parses cleanly")
	var ithar_int: Dictionary = LOOK.of("glasswrights")["interior"]
	var wall_max := float(ithar_int["wall_max"])
	# R3 (Order 18B): gw_in_socket multiplies the frame role in the interior bake (interior_trim.py); the socket stays a
	# recess under a quarter of every warm role, so sockets read deep and dimensional, never a lit bronze plate (R2's
	# [0.36, 0.32, 0.24] tint is outside this guide).
	var sock: Array = ithar_int["zone_tint"]["gw_in_socket"]
	var table_ok := is_equal_approx(wall_max, 0.45) and sock.size() == 3
	for c in sock:
		table_ok = table_ok and (c is float or c is int) and float(c) >= 0.0 and float(c) <= 2.0
	var warm := true
	var darkest := INF
	for role_name in ["glass", "glass_strut", "wall", "deck", "frame", "cut_edge"]:
		var rgb: Vector3 = RUPTURE.role_rgb(ithar_int, role_name)
		table_ok = table_ok and rgb[rgb.min_axis_index()] >= 0.0 and rgb[rgb.max_axis_index()] <= 1.0
		warm = warm and rgb.x > rgb.z and rgb[rgb.max_axis_index()] <= wall_max
		darkest = minf(darkest, (rgb.x + rgb.y + rgb.z) / 3.0)
	_check(table_ok, "ithar.interior agrees on wall_max 0.45, and its warm roles and gw_in_socket tint are valid colours")
	_look(warm, "ithar.interior roles are warm ivory-pearl/gilt within the 0.45 wall guide")
	if table_ok:
		var frame_rgb: Vector3 = RUPTURE.role_rgb(ithar_int, "frame")
		var sock_rgb := Vector3(frame_rgb.x * float(sock[0]), frame_rgb.y * float(sock[1]), frame_rgb.z * float(sock[2]))
		_look(sock_rgb[sock_rgb.max_axis_index()] < darkest * 0.25,
			"gw_in_socket keeps sockets a dark recess %s, under a quarter of the darkest warm role (%.3f)" % [str(sock_rgb), darkest])
	var baked := RegEx.create_from_string("lit = mix\\(lit, baked, role == 3 \\|\\| role == 2 \\? [0-9.]+ : [0-9.]+\\)").search(SH.INTERIOR)
	var polish := RegEx.create_from_string("float polish = glass_frame \\? [0-9.]+ : \\(role == 3 \\|\\| role == 2 \\? [0-9.]+ : [0-9.]+\\);").search(SH.INTERIOR)
	var gilt := RegEx.create_from_string("METALLIC = mix\\(base_metal, glass_frame \\? ([0-9.]+) : 0.0, open_f\\);").search(SH.INTERIOR)
	var fres := RegEx.create_from_string("em \\+= mix\\(vec3\\([0-9.]+, [0-9.]+, [0-9.]+\\), gprism, [0-9.]+\\) \\* gfres \\* [0-9.]+ \\* open_f \\* \\(1.0 - wr \\* [0-9.]+\\);").search(SH.INTERIOR)
	_check(baked != null and polish != null and gilt != null and float(gilt.get_string(1)) > 0.0 and fres != null,
		"INTERIOR preserves baked crystal colour, polishes glass, adds gilt metallic frames and wreck-dimmed Fresnel rim")

	# 4. Scorch layer paints Glasswright fracture planes as glossy pearl glass facets.
	var plane_alb := RegEx.create_from_string("ALBEDO = mix\\(ALBEDO, vec3\\([0-9.]+, [0-9.]+, [0-9.]+\\), fx_gfp \\* ([0-9.]+)\\);").search(SCORCH.HULL_BLOCK)
	var plane_rough := RegEx.create_from_string("ROUGHNESS = mix\\(ROUGHNESS, ([0-9.]+), fx_gfp \\* ([0-9.]+)\\);").search(SCORCH.HULL_BLOCK)
	_check(plane_alb != null and plane_rough != null and float(plane_alb.get_string(1)) <= 1.0 and float(plane_rough.get_string(2)) <= 1.0,
		"scorch layer paints Glasswright fracture planes as pearl glass facets keyed on fx_gfp")
	_look(plane_rough != null and float(plane_rough.get_string(1)) <= 0.22,
		"scorch fracture planes stay glossy (roughness %s, guide 0.22)" % (plane_rough.get_string(1) if plane_rough != null else "missing"))


# An upper bound on one emission statement: every colour, Fresnel, flicker and mask term set to 1 (each runs 0 to 1),
# so a parenthesised gain such as the shard's (0.01 + 0.07 * gfres) counts in full, not just "* <float>" factors.
# Returns -1.0 when the statement cannot be bounded: any minus sign (spaced, compact or a negative literal; shader
# gains use no exponents) would make the 1s an under-estimate, and an unknown call (vec3, pow) does not parse.
func _em_peak(stmt: String) -> float:
	if stmt.contains("-"):
		return -1.0
	var src := stmt.replace("mix(", "lerp(")
	var out := ""
	var at := 0
	for m in RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*(?:\\.[xyzwrgba]+)?").search_all(src):
		var word := m.get_string()
		out += src.substr(at, m.get_start() - at)
		out += word if word in ["lerp", "clamp", "max", "min"] else "1.0"
		at = m.get_end()
	out += src.substr(at)
	var ex := Expression.new()
	if ex.parse(out) != OK:
		return -1.0
	var v = ex.execute()
	if ex.has_execute_failed() or not (v is float or v is int):
		return -1.0
	return float(v)


# Every emission write in one shader block: "em =" and "em +=" (an "em -=" cannot be bounded). The block's bound is
# its brightest "em =" plus every "em +=", since an add may land on any part, so an added term such as
# "em += pearl * 0.05;" can slip past neither the bound nor the flat pearl self-glow guard.
func _em_block(text: String) -> Dictionary:
	var sets: Array[float] = []
	var adds := 0.0
	var bounded := true
	var pearl := false
	var count := 0
	for m in RegEx.create_from_string("\\bem\\s*([-+]?=)(?!=)\\s*([^;]*);").search_all(text):
		count += 1
		var peak := _em_peak(m.get_string(2)) if m.get_string(1) != "-=" else -1.0
		bounded = bounded and peak >= 0.0
		pearl = pearl or m.get_string(2).contains("pearl")
		if m.get_string(1) == "=":
			sets.append(snappedf(peak, 0.001))
		else:
			adds += maxf(peak, 0.0)
	var top := adds
	for s in sets:
		top = maxf(top, s + adds)
	return {"count": count, "sets": sets, "adds": snappedf(adds, 0.001), "top": top, "bounded": bounded, "pearl": pearl}


func _check_hull_anchored() -> void:
	# R3 (Order 18B RTX 5080 PNGs, Ryan: "the wound reads much brighter than the rest of the ship, so it looks odd"):
	# I15_11 hull 40 to 53 mean luminance against a 129 wound centre with crack peaks at 255; I8_37 hull 124 against
	# 166 with overlapping cracks at 254. Every pearl albedo the wound paints stays in the hull's own dim ivory range,
	# and its self-emission stays a faint catch, so a wound can never self-light past the glass it sits in.
	# Every level below is a look guide (RULEBOOK 0.4, R555, R556) and prints a sheet warning; what fails is structure:
	# each branch and statement found and readable, valid ranges, no flat pearl self-glow, the Eclipse lip kept at 0.12.
	const PEARL_MAX := 0.50   # R2 painted 0.78 to 0.96; the hull's lit ivory ribs sit near 0.3
	var dm := HULL.damage_material(StandardMaterial3D.new(), Transform3D.IDENTITY, {"count": 0}, 24.0)
	var hull_code: String = dm.shader.code
	var hole := _branch(SH.HOLE, "// Issue 4048 (Ryan, Dec 16 2026: \"very cheap", "em_hdr = vec3(0.0);")
	var mark := _branch(SH.MARK, "if (wound_v2 == 4 && style != 16 && style != 17 && style != 18) {", "} else if (null_fallback) {")
	var craze := _branch(hull_code, "if (fx_v2 == 4 && !fx_back_face) {", "if (fx_scorch_count > 0) {")
	var liner := _branch(hull_code, "} else if (fx_v2 == 4) {\n\t\t// Issue 4048: inner face", "\n\t}\n}")
	var planes := _branch(SCORCH.HULL_BLOCK, "} else if (fx_v2 == 4) {", "ROUGHNESS = mix(ROUGHNESS, ")
	var rim := _branch(SH.INTERIOR, "// Issue 4048: exposed glass ribs", "// The small physical core")
	# 1. Pearl albedo targets: the HOLE pearl and came collar, the MARK pearl and its line peak, the hull craze, the
	#    scorch fracture plane and the INTERIOR rim tint. A count guard keeps a renamed literal from passing unseen.
	var pearl_re := RegEx.create_from_string(
		"(?:vec3 pearl = |base = |ALBEDO = mix\\(ALBEDO, |alb = mix\\(mix\\(pearl, |em \\+= mix\\()vec3\\((-?[0-9.]+), (-?[0-9.]+), (-?[0-9.]+)\\)")
	var pearls: Array[Vector3] = []
	for text in [hole, mark, craze, planes, rim]:
		for m in pearl_re.search_all(text):
			pearls.append(Vector3(float(m.get_string(1)), float(m.get_string(2)), float(m.get_string(3))))
	var brightest := 0.0
	var valid := true
	for p in pearls:
		brightest = maxf(brightest, p[p.max_axis_index()])
		valid = valid and p[p.min_axis_index()] >= 0.0 and p[p.max_axis_index()] <= 1.0
	_check(pearls.size() >= 7 and not hole.is_empty() and not mark.is_empty() and not craze.is_empty()
		and not planes.is_empty() and not rim.is_empty(),
		"the hull-anchor guard reads every Glasswright pearl albedo target (%d literals across 5 branches)" % pearls.size())
	_check(valid, "every Glasswright pearl albedo literal is a valid colour, each channel 0 to 1 %s" % str(pearls))
	_look(brightest <= PEARL_MAX,
		"wound, crack, craze, fracture-plane and rim pearls stay hull-anchored (brightest %.2f, guide %.2f; R2 painted 0.78 to 0.96)"
		% [brightest, PEARL_MAX])
	# 2. HOLE self-emission, bounded per statement with parenthesised gains in full (R2: base 0.15, shard 0.28, seam
	#    0.32). A flat pearl self-glow term (R2 rim and cane) is structure, not a level, so it still fails.
	var hb := _em_block(hole)
	_check(int(hb["count"]) >= 6 and bool(hb["bounded"]) and not bool(hb["pearl"]),
		"HOLE glass self-emission is readable and bounded in all %d em = / em += statements, parenthesised gains included, with no flat pearl self-glow"
		% int(hb["count"]))
	_look(float(hb["top"]) <= 0.15,
		"HOLE glass self-emission stays a faint Fresnel and jewel catch: bounds %s for base, rim, came, cane, shard, seam, plus %.3f added (top %.3f, guide 0.15)"
		% [str(hb["sets"]), float(hb["adds"]), float(hb["top"])])
	# 3. MARK crack: the glass fracture's own base self-emission (star, prism, grazing and glint terms) and its decal
	#    opacity (R2 0.69 and 0.46 / 0.90). The shared fresh-hit edge_glow (first 2.5 s) and fx_gain apply downstream of
	#    this branch for every faction, so this bounds the fracture's contribution only.
	var mb := _em_block(mark)
	var mark_peak: float = float(mb["top"]) if int(mb["count"]) >= 1 and bool(mb["bounded"]) else -1.0
	var mark_a := RegEx.create_from_string("a = cover \\* \\(style == 14 \\? ([0-9.]+) : ([0-9.]+)\\);").search(mark)
	_check(mark_peak >= 0.0 and not bool(mb["pearl"]) and mark_a != null and float(mark_a.get_string(1)) <= 1.0
		and float(mark_a.get_string(2)) <= 1.0,
		"MARK glass-fracture base self-emission is readable and bounded in all %d em = / em += statements with no flat pearl self-glow, and its decal opacity is a valid 0 to 1 coverage"
		% int(mb["count"]))
	_look(mark_peak <= 0.20 and mark_a != null and float(mark_a.get_string(1)) <= 0.35 and float(mark_a.get_string(2)) <= 0.60,
		"MARK glass-fracture base self-emission peaks at %.3f (guide 0.20) with decal opacity %s (guide 0.35 / 0.60), before the shared fresh-hit edge_glow and fx_gain"
		% [mark_peak, "%s / %s" % [mark_a.get_string(1), mark_a.get_string(2)] if mark_a != null else "missing"])
	# 4. Hull craze, lip, back-face liner, scorch fracture planes and interior rim emission (R2 0.09, 0.05, 0.08, 0.38,
	#    0.05). The Eclipse lip value is another faction's, so keeping it at 0.12 is structure and still fails.
	var craze_em := RegEx.create_from_string("\\(([0-9.]+) \\+ ([0-9.]+) \\* fx_gfres\\)").search(craze)
	var lip := RegEx.create_from_string("\\(fx_v2 == 5 \\? ([0-9.]+) : ([0-9.]+)\\)").search(hull_code)
	var bfr := RegEx.create_from_string("fx_gw_bfr \\* ([0-9.]+) \\* opening").search(liner)
	var plane_em := RegEx.create_from_string("\\* \\(([0-9.]+) \\+ ([0-9.]+) \\* fx_heat\\);").search(planes)
	var rim_em := RegEx.create_from_string("gfres \\* ([0-9.]+) \\* open_f").search(rim)
	var found: bool = craze_em != null and lip != null and bfr != null and plane_em != null and rim_em != null
	_check(found and is_equal_approx(float(lip.get_string(1)), 0.12),
		"hull craze, lip, back-face liner, scorch fracture-plane and interior rim emission are readable, and the Eclipse lip stays 0.12")
	if found:
		var levels := [float(craze_em.get_string(1)) + float(craze_em.get_string(2)), float(lip.get_string(2)),
			float(bfr.get_string(1)), float(plane_em.get_string(1)) + float(plane_em.get_string(2)), float(rim_em.get_string(1))]
		_look(levels[0] <= 0.05 and levels[1] <= 0.03 and levels[2] <= 0.04 and levels[3] <= 0.15 and levels[4] <= 0.03,
			"Glasswright craze, lip, back-face liner, scorch fracture-plane and interior rim self-emission stay faint %s (guides 0.05, 0.03, 0.04, 0.15, 0.03)"
			% str(levels))


func _ship(faction: String):
	var body := Node3D.new()
	world.add_child(body)
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	part.mesh = box
	part.material_override = StandardMaterial3D.new()
	body.add_child(part)
	fx.add_ship(faction, body, {"faction": faction, "cls": "Cruiser", "meshes": [part], "shielded": false})
	var ship = fx.ship(faction)
	ship.wounds_v2 = true
	return ship


func _check_plume() -> void:
	_check(not GAS_BATCH.batched_code(SH.DAMAGE_PLUME).is_empty(), "fx_gas_batch batched_code(DAMAGE_PLUME) still succeeds")
	var plume_sh := Shader.new()
	plume_sh.code = SH.DAMAGE_PLUME
	_check(plume_sh.get_shader_uniform_list().any(func(u): return u["name"] == "sheath_prism")
		and SH.DAMAGE_PLUME.contains("float film = 4.0 * sheet.a * (1.0 - sheet.a);")
		and SH.DAMAGE_PLUME.contains("sheath_light += colour_core * spectrum * film * sheath_prism * 0.32 * fx_gain;"),
		"DAMAGE_PLUME parses cleanly and includes cold coolant contour shimmer (film + sheath_prism)")
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "death_story": "on", "shake": 0.0})
	var glass = _ship("glasswrights")
	var sun = _ship("sunward")
	for form in [PLUME.Form.WOUND, PLUME.Form.VENT, PLUME.Form.DENT]:
		var g := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 4.0, form, glass.fac, 0.0, "g%d" % form, glass._plume_glow(), glass._plume_profile())
		var v := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 4.0, form, sun.fac, 0.0, "v%d" % form, sun._plume_glow(), sun._plume_profile())
		var gm := g.material_override as ShaderMaterial
		var vm := v.material_override as ShaderMaterial
		var sheath: Vector3 = gm.get_shader_parameter("colour_sheath")
		var dims: Vector2 = gm.get_shader_parameter("dimensions")
		var vdims: Vector2 = vm.get_shader_parameter("dimensions")
		var gp: float = float(gm.get_shader_parameter("sheath_prism"))
		var want_prism := 0.78 if form == PLUME.Form.WOUND else 0.56
		var vp = vm.get_shader_parameter("sheath_prism")
		_check(float(gm.get_shader_parameter("density")) <= 0.22 and is_equal_approx(gp, want_prism)
			and is_equal_approx(float(gm.get_shader_parameter("loop_curl")), 0.065)
			and is_equal_approx(float(gm.get_shader_parameter("loop_tip")), 0.48)
			and sheath.x > 0.40 and sheath.y > 0.65 and sheath.z > 0.85 and sheath.z >= sheath.x
			and float(gm.get_shader_parameter("core_power")) == 0.0 and dims.x < vdims.x
			and is_equal_approx(dims.x, dims.y * 0.34),
			"form %d: Glasswright vapour is thin (density %.2f), narrow, pale pearl-cyan %s with prism %.2f and core_power 0.0"
			% [form, float(gm.get_shader_parameter("density")), str(sheath), gp])
		_check(float(vp if vp != null else 0.0) == 0.0 and float(vm.get_shader_parameter("density")) >= 0.42,
			"form %d: the Sunward plume is unchanged (no prism, its own density)" % form)
		g.free()
		v.free()
	# Check fx_ship emitter alignment along the broken cane normal and shortened length.
	glass._anchors["a1"] = {"p": Vector3(0, 2.0, 0), "n": Vector3(0, 0, 1), "t": {}}
	var em_w := {"kind": "fire", "st": 4, "sec": 1, "id": "gw_align_w"}
	var em_v := {"kind": "vent", "st": 4, "sec": 1, "id": "gw_align_v"}
	_check(glass._build_damage_emitter(fx, em_w) and glass._build_damage_emitter(fx, em_v),
		"fx_ship builds Glasswright wound and vent emitters")
	var ax_w: Vector3 = (em_w["mat"] as ShaderMaterial).get_shader_parameter("axis_local")
	var dim_w: Vector2 = (em_w["mat"] as ShaderMaterial).get_shader_parameter("dimensions")
	var dim_v: Vector2 = (em_v["mat"] as ShaderMaterial).get_shader_parameter("dimensions")
	_check(ax_w.is_equal_approx(Vector3(0, 0, 1))
		and is_equal_approx(dim_w.y, glass.hull.L * 0.19 * 0.72)
		and is_equal_approx(dim_v.y, glass.hull.L * 0.19 * 0.62),
		"fx_ship aligns Glasswright emitters along surface normal with compact broken-cane reach")
	fx.release()
	world.free()


func _run() -> void:
	_check_hull()
	_check_mouth()
	_check_edge()
	_check_slot()
	_check_double_wall()
	_check_shaders()
	_check_hull_anchored()
	_check_plume()
	FX.clear_static()
	print("GLASSWRIGHT_WOUNDS_4048 failures=", failures, " look_warnings=", looks)
	quit(1 if failures else 0)
