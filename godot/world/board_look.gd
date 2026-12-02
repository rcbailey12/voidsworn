extends RefCounted
# Board presentation trial (Ryan, Nov 1 16:12: "it almost ends up just looking like a board game on top of a cool
# background"). Four ways to draw the board, switchable while playing so Ryan can pick one; nothing here touches the
# rules or which hexes a ship can reach.
#   today     the grey plate and tinted terrain hexes, with a plain distance-faded grid
#   holo      A "holo war-table": no plate and no fills; faint holographic grid lines that fade away from the ship that is
#             up and from the cursor; terrain shown by its 3D objects and a thin holo edge; the move area a glowing footprint
#   living    B "living terrain": grid all but gone (hover and planned moves only); nebula, ion storm, debris and the
#             gravity well become real things in space, with only a faint edge for the hex footprint
#   cine      C "tactical toggle": A's grid and footprint with B's terrain, plus one key (Z) or the Grid button that
#             brings up a full tactical grid (tactical = true)
# Players open in cine. Set VS_BOARD_LOOK_DEV=1 to use F8, VS_BOARD_LOOK or the saved trial preference.

const LOOKS := ["today", "holo", "living", "cine"]
const NAMES := {"today": "Today", "holo": "A  Holo war-table", "living": "B  Living terrain", "cine": "C  Cinematic + tactical toggle"}
const CFG := "user://board_look.cfg"

static var look := ""
static var tactical := false


static func developer_enabled() -> bool:
	return OS.get_environment("VS_BOARD_LOOK_DEV") == "1"


static func current() -> String:
	if look != "":
		return look
	look = "cine"
	if not developer_enabled():
		return look
	var env := OS.get_environment("VS_BOARD_LOOK")
	if LOOKS.has(env):
		look = env
	else:
		var cf := ConfigFile.new()
		if cf.load(CFG) == OK:
			var v := str(cf.get_value("board", "look", "cine"))
			if LOOKS.has(v):
				look = v
	return look


static func set_look(l: String, save := true) -> void:
	if not LOOKS.has(l):
		return
	look = l
	if l != "cine":
		tactical = false
	if save and developer_enabled():
		var cf := ConfigFile.new()
		cf.set_value("board", "look", l)
		cf.save(CFG)


static func next() -> String:
	var i := LOOKS.find(current())
	set_look(LOOKS[(i + 1) % LOOKS.size()])
	return look


# what each part of the board does in the current look (one place, so board.gd and world.gd agree)
static func spec() -> Dictionary:
	var l := current()
	if l == "cine" and tactical:
		return {"plate": false, "underlay": 0.45, "fills": true, "grid": "tactical", "terrain_edge": 0.9, "gas_edge": 0.9, "hazard_edge": 0.0, "solid_edge": 0.7, "cover_edge": 0.9, "reach": "holo", "living": true, "gas_k": 0.3, "old_clouds": false, "funnel": true}
	match l:
		"holo":
			return {"plate": false, "underlay": 0.0, "fills": false, "grid": "holo", "terrain_edge": 0.75, "reach": "holo", "living": false, "gas_k": 1.0, "old_clouds": true, "funnel": true}
		"living":
			return {"plate": false, "underlay": 0.0, "fills": false, "grid": "ghost", "terrain_edge": 0.3, "reach": "today", "living": true, "gas_k": 1.0, "old_clouds": false, "funnel": false}
		"cine":
			# step 2: no hex outline round natural terrain (nebula, ion storm, debris, rock): the gas, wrecks and rocks show it;
			# Z shows the hexes (gas_edge: those edges; terrain_edge: objective zones and the dead star's rings).
			# Issue 1267: hazard_edge, a faint line round only the outside of nebula and storm patches (Z's gas_edge
			# already draws them, so Z sets it to 0)
			# Issue 1359 (Ryan, Nov 20): the amber rim round solid ground and the tan one round debris cover show here only for
			# the patch under the cursor (edge_hover); Z shows every patch (solid_edge, cover_edge above). Same day, "Only with
			# Z": the enemy reach hatching is hidden here (hatch_hidden) and shows board-wide with Z
			return {"plate": false, "underlay": 0.0, "fills": false, "grid": "holo", "terrain_edge": 0.3, "gas_edge": 0.0, "hazard_edge": 0.25, "solid_edge": 0.0, "cover_edge": 0.0, "edge_hover": true, "hover_solid": 0.5, "hover_cover": 0.35, "hatch_hidden": true, "reach": "holo", "living": true, "gas_k": 1.0, "old_clouds": false, "funnel": true}
	return {"plate": true, "underlay": 1.0, "fills": true, "grid": "today", "terrain_edge": 0.0, "reach": "today", "living": false, "gas_k": 1.0, "old_clouds": true, "funnel": false}
