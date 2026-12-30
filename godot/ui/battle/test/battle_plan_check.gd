extends SceneTree
## EDA-3. Inspect the exact seats, words and points that go to the painter, then shoot both sides.
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const Guard := preload("res://tools/ci/check_guard.gd")
const Kit := preload("res://tools/ci/fuzz_kit.gd")
const Card := preload("res://ui/battle/battle_plan_card.gd")
const Watch := preload("res://ui/battle/threat_watch.gd")
const HUD := preload("res://ui/battle/hud_model.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const HUNTERS := 40
var K := Kit.new("battle_plan", "res://ui/battle/test/battle_plan_check.gd")
var R:
	get: return K.R
var bad := 0
var pairs := 0
var wide := 0
var drawn := 0
var closed := 0

# Observe the final font runs, after scale, shrink and the one allowed name cut.
class MeasuredCard extends Card:
	var faults := []
	var lines := []
	var ink := []
	var hulls := []
	var diamonds := []

	func _write(r: Rect2, value: String, col: Color, font: Font, align: HorizontalAlignment, fs: int) -> void:
		var width := font.get_string_size(value, align, -1, fs).x
		if width > floorf(r.size.x * k): faults.append("text too wide: %s at %s" % [value, k])
		if fs < Scale.px(17, k): faults.append("small text: " + value)
		if col == GS.HUNTER and not layout.head.encloses(r): faults.append("Hunter tint outside head")
		if layout.boxes.has("clock") and layout.boxes.shield.encloses(r):
			if align != HORIZONTAL_ALIGNMENT_LEFT or r.end.x + 8 > layout.boxes.hull.position.x: faults.append("shield reads as hull")
		if layout.boxes.has("attack") and layout.boxes.attack.encloses(r):
			if r.position.x < layout.boxes.attack.position.x + 39 or r.end.x > layout.boxes.attack.end.x - 14:
				faults.append("weapon label crowds icon or chevron")
		if r == layout.boxes.name and value != layout.words.name:
			var stem := value.trim_suffix("...")
			if fs != Scale.px(17, k) or not value.ends_with("...") or stem.is_empty() or stem.ends_with(" ") or not layout.words.name.begins_with(stem):
				faults.append("premature name cut")
		for old in ink:
			if old.intersects(r): faults.append("two lines overlap: " + value)
		ink.append(r)
		lines.append(value)
		super(r, value, col, font, align, fs)

	func _hex(points: PackedVector2Array, col: Color, weight: float) -> void:
		if col == RED:
			var bounds := Rect2(points[0], Vector2.ZERO)
			for point in points: bounds = bounds.expand(point)
			if bounds.intersects(layout.boxes.rear): faults.append("red hex touches stern title")
		super(points, col, weight)

	func _ship(code: String, r: Rect2, dir: Vector2, col: Color) -> void:
		hulls.append([code, dir, col])
		super(code, r, dir, col)

	func _diamond(c: Vector2, radius: float, col: Color, fill := 1.0) -> void:
		if layout.boxes.has("clock") and layout.boxes.clock.has_point(c): diamonds.append(clampf(fill, 0, 1))
		super(c, radius, col, fill)

var card := MeasuredCard.new()

func _init() -> void:
	Guard.arm(self, "battle_plan_check")
	_run.call_deferred()

func check(ok: bool, reason: String) -> void:
	if not ok:
		bad += 1
		if bad <= 16: printerr("FAIL  ", reason)

func _run() -> void:
	var error := K.load_rules()
	if error != "":
		printerr("FAIL  ", error)
		quit(1)
		return
	root.add_child(card)
	card.draw.connect(func(): drawn += 1)
	card.close_requested.connect(func(): closed += 1)
	for fac in Kit.FACTIONS: await _boss(fac)
	for n in HUNTERS: await _hunter(n)
	await _edges()
	check(wide > 0 and wide < HUNTERS, "Both Hunter forms reached")
	check(pairs >= HUNTERS + 6, "Each foe took a rear and a front shot")
	check(drawn >= HUNTERS + 6, "All forms really drew")
	check(closed == 1, "Only X requested close")
	card.free()
	Caches.clear_all()
	var fault := K._faults.take()
	check(fault == "", "engine fault: " + fault)
	K.close()
	print("battle_plan_check: %s (6 bosses, %d seeded Hunters, %d broadside, %d real shot pairs, %d draws, %d failures)" % [
		"PASS" if bad == 0 else "FAIL", HUNTERS, wide, pairs, drawn, bad])
	quit(1 if bad else 0)

func _state() -> String:
	return var_to_str([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, K.api.phase, K.api.version])

func _read(ship: Dictionary, scale_k := 1.0) -> Dictionary:
	var before := _state()
	card.setup(R, ship.id, scale_k)
	var layout := card.layout
	if not layout.is_empty():
		for key in layout.boxes:
			var tip := card._get_tooltip(layout.boxes[key].get_center() * scale_k)
			check(tip == layout.tips.get(key, ""), "hover at " + key)
	check(before == _state(), "opening, picking and hovering left the battle, run and dice untouched")
	return layout

func _geometry(s: Dictionary, hunter: bool, broad: bool) -> void:
	check(s.bounds.size == Vector2(500, 285 if hunter else 305), "card bounds")
	check(s.head.size.y == 54 and s.well.size.y == (156 if hunter else 176) and s.bar.size.y == 52, "region heights")
	var seen := []
	for region in [s.head, s.well, s.bar]:
		check(s.bounds.encloses(region), "region inside card")
		for other in seen: check(not other.intersects(region), "regions overlap")
		seen.append(region)
	seen.clear()
	for key in s.boxes:
		var r: Rect2 = s.boxes[key]
		check(r.has_area() and (s.head.encloses(r) or s.well.encloses(r) or s.bar.encloses(r)), "unseated " + key)
		for other in seen: check(not r.intersects(s.boxes[other]), "%s overlaps %s" % [key, other])
		seen.append(key)
	var center: Vector2 = s.boxes.foe.get_center()
	var expected := Vector2.UP if broad else Vector2.LEFT
	check(s.bow == expected and s.wide == broad, "form must follow gun power, broadside = %s" % broad)
	for degree in range(-180, 181):
		var in_zone: bool = R._in_arc_angle(degree, "P") or R._in_arc_angle(degree, "S") if broad else R._in_arc_angle(degree, "F")
		var colored: bool = s.spans.any(func(span): return degree >= span[0] and degree <= span[1])
		check(colored == in_zone, "kill zone disagrees at %d" % degree)
	var angle := absf(rad_to_deg(expected.angle_to(s.point - center)))
	check(is_equal_approx(angle, 180.0) and R._quad_at(angle) == 2 and R._arc_bits(angle) == 1, "green point at %.2f degrees" % angle)
	check(s.well.has_point(s.point) and not s.boxes.values().any(func(r): return r.has_point(s.point)), "green tip is visible")
	var rear: Rect2 = s.boxes.rear
	var bearing := absf(rad_to_deg(expected.angle_to(rear.get_center() - center)))
	check(bearing > 150.5 and R._arc_bits(bearing) == 1, "stern title at %.2f degrees" % bearing)
	check(s.well.encloses(s.callout) and s.callout.encloses(s.boxes.gain), "green frame contains the gain")
	if broad:
		check(s.callout.encloses(rear) and rear.position.y > s.point.y, "stern title below arrow in green frame")
		for x in [rear.position.x, rear.end.x]:
			for y in [rear.position.y, rear.end.y]:
				var corner := rad_to_deg(expected.angle_to(Vector2(x, y) - center))
				check(R._arc_bits(corner) == 1, "stern title corner in flank fire at %.2f degrees" % corner)
	for key in s.boxes:
		if key not in ["gain", "rear"]: check(not s.callout.intersects(s.boxes[key]), "green frame overlaps " + key)
	check(s.boxes.foe.size.y > s.boxes.foe.size.x if broad else s.boxes.foe.size.x > s.boxes.foe.size.y, "hull follows form")

func _guns(foe: Dictionary, bearing: float) -> Array:
	var guns := []
	for w in foe.weapons:
		if w.k != "flak" and not R.ge(w.get("off"), 99) and R._in_arc_angle(bearing, w.arc): guns.append(w)
	return guns

func _damage(guns: Array, foe: Dictionary) -> float:
	var total := 0.0
	for w in guns: total += w.shots * w.dmg * foe.dmg
	return total

func _figure(w: Dictionary, foe: Dictionary) -> String:
	return "%dx%d" % [w.shots, roundi(w.dmg * foe.dmg)]

func _best(guns: Array, foe: Dictionary) -> Array:
	var high := 0.0
	for w in guns: high = maxf(high, w.shots * w.dmg)
	return guns.filter(func(w): return w.shots * w.dmg == high).map(func(w): return _figure(w, foe))

func _figures(foe: Dictionary, ship: Dictionary, hunter: bool) -> void:
	var s := _read(ship)
	if s.is_empty():
		check(false, "missing plan for " + foe.name)
		return
	var w: Dictionary = s.words
	var front := _guns(foe, 0)
	var stern := _guns(foe, 180)
	var side := _guns(foe, 90)
	var port := _guns(foe, -90)
	if _damage(port, foe) > _damage(side, foe): side = port
	var shell: float = R.novaDamage(foe, ship, ship) if foe.ab == "nova" else 0.0
	var broad := _damage(side, foe) > _damage(front, foe) + shell
	if hunter and broad: wide += 1
	_geometry(s, hunter, broad)
	var full_name: String = HUD.hunter_info(R, R.TB).name if hunter else foe.name
	check(w.name == full_name.to_upper() and card.spec.unit == foe.id, "live ship name")
	check(w.role == ("HUNTER" if hunter else "SECTOR BOSS"), "role")
	check(w.hull == str(roundi(foe.hp)) and w.shield == str(roundi(foe.shp)), "live hull and shield")
	check(is_equal_approx(card.spec.armor, R.effectiveDefenses(foe).armor), "current armor")
	var best := [str(roundi(shell))] if shell and not broad else _best(side if broad else front, foe)
	check(w.has("take") == (not best.is_empty()), "kill zone only with a gun")
	if not best.is_empty():
		check(w.take in best.map(func(fig): return "YOU TAKE %s DMG" % fig), "kill zone damage " + w.take)
		check(s.tips.take == "Before shields and armor.", "raw damage hover")
	check(s.boxes.has("side") == (not broad and not side.is_empty()), "side box only for a separate side gun")
	if s.boxes.has("side"): check(w.side_fig in _best(side, foe), "heaviest side gun")
	var line := "NO CANNON FIRE" if shell else ("NO GUNS" if stern.is_empty() else "TURRETS ONLY")
	check(w.line == line and w.rear == ("SAFE FLANK" if not broad and line == "NO GUNS" else "WEAKSPOT"), "%s stern title and guns" % foe.fac)
	var turrets := "Hull damage only."
	for gun in stern: turrets += "\n%s  %s" % [gun.n, _figure(gun, foe)]
	check(s.tips.gain == turrets, "turrets on hover")
	var t: Dictionary = card.spec.threat
	if not hunter:
		check(t == Watch.read(R, ship.id, R.B.alt != false), "same warning as the pill")
		check((w.rear == "SAFE FLANK") == (foe.fac == "hullbreakers"), "only the Battle-barge is safe")
	else:
		var strength: String = R.hunter_entry(R.TB.HUNTER_TRAITS, R.B.hunter.traits[0], foe.fac).n
		check((w.timing + " " + w.when).strip_edges() == strength.to_upper() and w.counter == "HIT REAR", "known trait and counter")
		check(w.fact in best.map(func(fig): return fig + " DMG"), "Hunter best gun")
	check(w.has("attack") == (not t.is_empty()), "no invented warning")
	if not t.is_empty():
		check(w.attack == t.name.to_upper() and w.fact == t.fact, "threat name and figure")
		if t.kind == &"gun": check(s.tips.attack == t.name and s.tips.timing == t.say, "gun name and trait hovers")
		check(w.counter == t.counter + (" -%d%%" % t.cut if t.cut else ""), "counter figure")
		if t.rounds: check(w.when == "%d ROUND%s" % [t.rounds, "" if t.rounds == 1 else "S"], "rounds")
		if t.kind != &"gun" and not t.rounds: check(w.when == ("ON ACTIVATION" if t.kind == &"cannon" else "THIS ROUND"), "immediate threat")
	_real_gain(foe, ship, w.gain)

# Match the distance to the nearest occupied hex on both shots. Amplify before the
# rules round to hull points and replay identical dice against an untouched copy.
func _real_gain(foe: Dictionary, ship: Dictionary, label: String) -> void:
	var saved: Dictionary = R.B
	var least := INF
	for i in ship.weapons.size():
		if ship.weapons[i].k == "flak" or R.jt(ship.weapons[i].get("off")): continue
		var hits := []
		for back in [false, true]:
			R.B = saved.duplicate(true)
			var target: Dictionary = K.api.unit(foe.id)
			var source: Dictionary = K.api.unit(ship.id)
			var gun: Dictionary = source.weapons[i]
			for u in R.B.units:
				if u.id not in [target.id, source.id]: u.dead = true
			target.merge({"shp": 0, "shMax": 0, "sh": [0, 0, 0, 0], "fold": null, "intercepts": 0,
				"hp": 1e12 * foe.hp / foe.maxHp, "maxHp": 1e12}, true)
			K.put(target, 16, 8, 0 if back else 3)
			var distance := 13 if gun.r == 13 else mini(3, gun.r)
			var gap := distance + int(not back and target.cls in R.TWO_HEX_CLS)
			K.put(source, 16 - gap, 8)
			source.crit = -1000
			gun.merge({"acc": 1000, "dmg": gun.dmg * 1e6, "shred": 0, "cdLeft": 0, "fired": false}, true)
			for f in 6:
				source.facing = f
				if R.canFire(source, gun, target): break
			check(R.hdist(source, target) == distance and R.canFire(source, gun, target), "gun in range at %d hexes" % distance)
			R.rng.rnd_seed(21)
			R.events.clear()
			check(R.shieldQuad(target, source) == (2 if back else 0), "shot quadrant")
			check(R.fireWeapon(source, i, target), "real shot from " + gun.n)
			var hit := 0.0
			for event in R.events:
				if event.t == "hit" and event.target == target.id: hit += event.hull
			check(hit > 100, "shot landed, shields down")
			hits.append(hit)
		if hits[0] > 0:
			pairs += 1
			least = minf(least, hits[1] / hits[0])
	R.B = saved
	R.events.clear()
	var percent := 100.0 * (least - 1.0)
	check(label == "YOU DEAL +%d%%" % floori(percent + 0.0001), "%s real shots +%.5f%%, saw %s" % [foe.name, percent, label])

func _paint() -> void:
	var before := _state()
	var count := drawn
	card.lines.clear()
	card.ink.clear()
	card.hulls.clear()
	card.diamonds.clear()
	await process_frame
	await process_frame
	check(drawn > count, "draw ran")
	for fault in card.faults: check(false, fault)
	card.faults.clear()
	var p := card.spec
	check([p.player, Vector2.RIGHT, Card.IVORY] in card.hulls and Card.IVORY != Card.GS.GLACIER, "ivory picked ship")
	check([p.enemy, card.layout.bow, Card.STEEL] in card.hulls, "enemy faces its kill zone")
	check(card.layout.words.rear in card.lines and card.layout.words.gain in card.lines, "projected facts reached the painter")
	if p.kind == &"hunter" and p.has("hunt_clock"):
		check(card.diamonds == [1.0, 0.5, 0.0, 0.0], "half-filled clock: %s" % [card.diamonds])
	else:
		check("HUNT CLOCK" not in card.lines and card.diamonds.is_empty(), "no clock painted on boss")
		check("SHIELD" in card.lines and "HULL" in card.lines, "both pool labels painted")
	check(before == _state(), "draw is read only")

func _boss(fac: String) -> void:
	var hull = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.jt(R.HULLS[id].get("boss")))[0]
	K.deal({"seed": 4792, "kind": "boss", "fac": fac, "enemies": [hull], "admiral": "malek", "fleet": ["penitent", "harrow"]})
	var foe: Dictionary = K.boss()
	var ship: Dictionary = K.P[0]
	foe.abCd = 2
	R.B.cmdEUsed = true
	_figures(foe, ship, false)
	check(card.spec.threat.is_empty() if foe.ab != "nova" else card.layout.words.timing == "READY IN", "cannon or no warning")
	check(not card.layout.boxes.has("clock"), "no clock without a run clock")
	await _paint()
	R.RUN.hunterClock = 1.5
	R.B.cmdENext = null
	R.B.cmdEUsed = false
	R.B.round = 3
	R.bossCmdTick()
	_figures(foe, ship, false)
	check(card.spec.threat.kind == &"command", "announced Command stays visible")
	if foe.ab == "nova": check("READY IN 2 ROUNDS" in card.layout.tips.kill, "cannon cooldown beside the Command")
	check(card.spec.get("hunt_clock") == 1.5, "campaign boss plan carries a live run clock")
	for data in [card.layout.boxes, card.layout.words, card.layout.tips]:
		check(not data.has("clock"), "campaign boss has no clock box, count or reset hover")
	await _paint()
	R.B.round = R.B.cmdENext
	check(_read(ship).words.when == "THIS ROUND", "Command fires this round")
	if foe.ab == "nova":
		foe.abCd = 0
		R.B.cmdEUsed = true
		check(_read(ship).words.when == ("YET" if R.daybreakBoss(foe) else "ON ACTIVATION") and "3-9 hexes forward" in card.layout.tips.timing, "conditional cannon")
		await _paint()

func _hunter(n: int) -> void:
	var dice := RandomNumberGenerator.new()
	dice.seed = 4792 + n
	var fac: String = Kit.FACTIONS[n % Kit.FACTIONS.size()]
	var traits: Array = R.TB.HUNTER_FAC[fac].traits
	var visit := floori(float(n) / Kit.FACTIONS.size())
	var hunter := {"fac": fac, "name": "Valk", "title": "Marshal", "epithet": "the Late", "persona": "proud",
		"traits": [traits[visit % traits.size()]], "weak": [], "revealed": [], "adapt": ["armor"] if n % 3 == 0 else [], "scars": n % 4}
	# The Penitent has no turret left to fire after the mid and prow sections break.
	var enemies: Array = ["penitent"] if n == 0 else (["h_dominion"] if n == 5 else K.hulls(fac, 3, dice))
	var deal := {"seed": 3100 + n, "admiral": "malek", "fleet": ["penitent", "harrow"], "fac": fac, "enemies": enemies, "hunter": hunter}
	var plain := {}
	for hidden in [false, true]:
		hunter.weak = R.TB.HUNTER_WEAK.keys() if hidden else []
		K.deal(deal.duplicate(true))
		K.E[0].t.boss = false
		K.E[0].boss = false
		R.RUN.hunterClock = 1.5
		var foe: Dictionary = K.E.filter(func(u): return R.jt(u.get("hunterFlag")))[0]
		var ship: Dictionary = K.P[0]
		if not hidden:
			_figures(foe, ship, true)
			if n == 0: check(card.layout.wide, "Penitent Hunter has two side wedges")
			if n == 5: check(not card.layout.wide, "Dominion Hunter has a forward wedge")
			check(card.layout.words.clock == "1/4" and card.spec.hunt_clock == 1.5, "clock shows one full diamond and one half")
			plain = {"spec": card.spec, "layout": card.layout}
			await _paint()
			if n in [0, 5]:
				for scale_k in [0.64, 0.9, 1.15, 1.3, 1.4]:
					_read(ship, scale_k)
					await _paint()
			continue
		var unseen := _read(ship)
		check(plain == {"spec": card.spec, "layout": unseen}, "unfound weaknesses changed Hunter %d" % n)
		if n == 0:
			R.damageSection(foe, "mid", foe.sec.mid.hp, ship)
			R.damageSection(foe, "prow", foe.sec.prow.hp, ship)
			var disarmed := _read(ship)
			check(disarmed.spans.is_empty() and not disarmed.boxes.has("take") and not disarmed.boxes.has("side"), "lost guns clear the red wedges and figures")
			check(not disarmed.boxes.has("attack"), "no blank red gun label")
			await _paint()
		var old: int = card.spec.you_deal_pct
		R.hunterTrip("flank")
		_read(ship)
		check(card.spec.you_deal_pct > old, "a found weakness counts")
		_real_gain(foe, ship, card.layout.words.gain)
		foe.dead = true
		foe.fled = n % 2 == 0
		check(_read(ship).is_empty() and not card.visible, "Hunter gone after death or flight")

func _edges() -> void:
	await _boss("meridian")
	var foe: Dictionary = K.boss()
	var ship: Dictionary = K.P[0]
	for armor in [0.0, 0.6, 0.8]:
		foe.armor = armor
		_figures(foe, ship, false)
	var high: int = card.spec.you_deal_pct
	var gun: Dictionary = ship.weapons[0]
	gun.armorPierce = 0.5
	gun.r = 13
	_figures(foe, ship, false)
	check(card.spec.you_deal_pct < high, "piercing gun gains less")
	gun.shred = 0.15
	foe.shp = 0
	R.syncShields(foe)
	foe.sec.mid.hp = 1
	R.applyHit(ship, gun, foe, 100.0, 1)
	check(foe.sec.mid.broken and foe.shredded > 0, "real section hit stripped armor")
	_figures(foe, ship, false)
	check(card.spec.armor < 0.8 and card.spec.side_guns.get("arc", "T") == "T", "destroyed side guns and armor loss")
	foe.name = "W".repeat(34)
	var first: String = card.spec.player
	R.B.cmdEUsed = false
	var saved := Scale.player
	for vs in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 1024), Vector2i(1440, 900), Vector2i(1024, 768)]:
		root.size = vs
		for factor in [0.9, 1.0, 1.15, 1.3]:
			Scale.set_player(factor)
			var k := Scale.k_for(vs)
			var s := _read(K.P[1], k)
			check(s.tips.name == foe.name and card.spec.player != first, "full 34-letter name on hover and new picked hull")
			check(card.size.is_equal_approx(s.bounds.size * k), "UI scale")
			_geometry(s, false, false)
			await _paint()
			check(foe.name not in card.lines and card.lines.any(func(line) -> bool: return str(line).ends_with("...") and foe.name.begins_with(str(line).trim_suffix("..."))), "long name was ellipsized only after it reached 17")
	Scale.set_player(saved)
	var before := _state()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	for key in ["foe", "close"]:
		click.position = card.layout.boxes[key].get_center() * card.k
		card._gui_input(click)
		check(closed == int(key == "close"), "close hit area " + key)
	check(_state() == before, "close is read only")
	foe.dead = true
	check(_read(ship).is_empty() and not card.visible, "dead boss clears last plan")
