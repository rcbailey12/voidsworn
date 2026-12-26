extends Node
## Stage the focus (issue 4663): while a menu or a dialog is up, the live 3D picture behind it goes slightly out of focus
## and the dim over it rises with the blur. Make it with T3.stage_focus(host): the strengths live in the kit's motion table.
##
## The blur is the engine's own far depth of field on the camera behind the overlay. Nothing reads the screen back, so the
## overlay's words, frame and buttons stay exactly as sharp as before (RULEBOOK 9.2: no glass, no frosted cards).
##
## The camera node is never written to. Its owner (the battle's camera rig, the map, a podium) keeps driving its own
## `attributes`, including the lens it moves during a close-up. The stage hands the render server a lens of its own that
## starts from the owner's settings, and hands the owner's back when the last overlay lets go.
##
## Overlays stack: Settings over the pause menu share one lens at the higher of their two levels, and a new one starts at
## the level already showing, so nothing pulses. One overlay's share ends with its host: closed, hidden or freed.
##
## Only the dim runs where the blur cannot or should not: no 3D camera, an orthographic one, the Compatibility renderer,
## physical camera attributes, the Low graphics setting, or VS_BATTLE_DOF=0.

const LENS := &"t3_stage_lens"   # camera metadata while staged: {"lens": CameraAttributesPractical, "levels": {stage id: level}}
const MIN_SHARE := 0.12          # a live view smaller than this much of the window is a portrait, not a backdrop
const STEP_MAX := 0.05           # s: a hitch while the menu builds never skips the focus pull
const FOCUS_START := 0.01        # m from the eye: the whole picture sits past the focus
const FOCUS_RAMP := 0.01
const CARRIED := ["exposure_multiplier", "exposure_sensitivity", "auto_exposure_enabled", "auto_exposure_scale",
	"auto_exposure_speed", "auto_exposure_min_sensitivity", "auto_exposure_max_sensitivity",
	"dof_blur_near_enabled", "dof_blur_near_distance", "dof_blur_near_transition"]

signal lens_sent(camera: Camera3D, attributes: CameraAttributes)   # what the render server was just told to use

var host: Node              # the overlay: a Control, or the CanvasLayer it lives on
var rm = null               # Reduce Motion: true, false, or null for the player's setting
var time := 0.0
var strength := 0.0
var through_hide := false   # stay staged while the host alone is hidden (another panel is standing in for it)
var renderer := ""          # checks: a renderer's name in place of the running one
var manual := false         # checks: only advance() moves the clock

var on := true:             # a host that outlives its dialogs switches its stage with this
	set(value):
		if value == on:
			return
		on = value
		if is_inside_tree():
			_watch(on)
			_wake()

var _level := 0.0           # 0 rest, 1 staged
var _dims: Array[WeakRef] = []
var _held := {}             # camera instance id -> true
var _views: Array[WeakRef] = []   # every 3D view on the canvas outside the host
var _tick := 0


func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # a pause menu stops the tree it opens over
	process_priority = 1000                   # after the camera's owner has set this frame's lens
	_watch(on)
	_wake()


func _exit_tree() -> void:
	_watch(false)
	_level = 0.0
	_let_go_all()
	_paint_dims()


## The overlay's own scrim: its opacity rises with the blur. Its colour is left alone.
func dim(scrim: CanvasItem) -> void:
	_dims.append(weakref(scrim))
	_paint_dims()


func level() -> float:
	return _level


func cameras() -> Array:
	return _held.keys().map(func(id): return instance_from_id(id)).filter(func(c): return c != null)


# ---------------------------------------------------------------- the clock
func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()   # real seconds: bullet time never slows a menu
	var dt := clampf(float(now - _tick) / 1000000.0, 0.0, STEP_MAX)
	_tick = now
	if not manual:
		advance(dt)


func advance(dt: float) -> void:
	if not _shown():
		_level = 0.0
		_let_go_all()
		_paint_dims()
		if not on:
			set_process(false)
		return
	var found := _cameras_behind()
	if _level == 0.0:
		_level = _level_showing(found)   # an overlay is already staged: carry on from there
	_level = 1.0 if time <= 0.0 or _kit().reduce_motion_for(self, rm) else move_toward(_level, 1.0, dt / time)
	for id in _held.keys():
		if not found.has(instance_from_id(id)):
			_let_go(id)
	for camera: Camera3D in found:
		_hold(camera)
	_paint_dims()


# The first step runs at once, so the opening frame already carries it (all of it under Reduce Motion).
func _wake() -> void:
	_tick = Time.get_ticks_usec()
	set_process(true)
	if not manual:
		advance(0.0)


func _shown() -> bool:
	if not on or not is_instance_valid(host) or not host.is_inside_tree() or host.is_queued_for_deletion():
		return false
	if host is CanvasLayer:
		return (host as CanvasLayer).visible
	if through_hide:
		var above := host.get_parent()
		return not above is CanvasItem or (above as CanvasItem).is_visible_in_tree()
	return (host as CanvasItem).is_visible_in_tree()


# The pull eases out: most of it lands early, the end is soft.
func _shape(at: float) -> float:
	return 1.0 - (1.0 - at) * (1.0 - at)


func _paint_dims() -> void:
	for ref in _dims:
		var scrim = ref.get_ref()
		if scrim != null:
			scrim.self_modulate.a = _shape(_level)
	_dims = _dims.filter(func(ref): return ref.get_ref() != null)


# ---------------------------------------------------------------- the pictures behind the overlay
func _cameras_behind() -> Array:
	var out := []
	if not _can_blur():
		return out
	var main_view := host.get_viewport()
	if not main_view.disable_3d:
		_add_camera(out, main_view.get_camera_3d())
	for ref in _views:
		var view = ref.get_ref()
		if view != null and _is_behind(view):
			for child in view.get_children():
				if child is SubViewport and child.render_target_update_mode in [SubViewport.UPDATE_WHEN_VISIBLE, SubViewport.UPDATE_WHEN_PARENT_VISIBLE, SubViewport.UPDATE_ALWAYS]:
					_add_camera(out, child.get_camera_3d())   # a one-shot portrait would keep the blur for good
	return out


func _add_camera(out: Array, camera: Camera3D) -> void:
	if camera != null and camera.projection == Camera3D.PROJECTION_PERSPECTIVE and not _own_lens(camera) is CameraAttributesPhysical:
		out.append(camera)


func _is_behind(view: SubViewportContainer) -> bool:
	if not view.is_inside_tree() or view.get_viewport() != host.get_viewport() or not view.is_visible_in_tree():
		return false
	var mine := _layer_of(host)
	var theirs := _layer_of(view)
	if theirs > mine or (theirs == mine and not host is CanvasLayer and not host.is_greater_than(view)):
		return false
	var window := view.get_viewport_rect()
	return view.get_global_rect().intersection(window).get_area() >= window.get_area() * MIN_SHARE


static func _layer_of(node: Node) -> int:
	if node is CanvasLayer:
		return node.layer
	var under := (node as CanvasItem).get_canvas_layer_node()
	return under.layer if under != null else 0


# New nodes are watched only while the stage is on: a battle adds thousands, and none of them are its business.
func _watch(active: bool) -> void:
	var added := get_tree().node_added
	if active == added.is_connected(_on_node_added):
		return
	_views.clear()
	if active:
		added.connect(_on_node_added)
		_scan(get_tree().root)
	else:
		added.disconnect(_on_node_added)


# A 3D scene holds no canvas views of its own, so its thousands of nodes are skipped.
func _scan(node: Node) -> void:
	if node == host or node is Node3D:
		return
	if node is SubViewportContainer:
		_views.append(weakref(node))
		return
	for child in node.get_children(true):
		_scan(child)


func _on_node_added(node: Node) -> void:
	if node is SubViewportContainer and not host.is_ancestor_of(node):
		_views = _views.filter(func(ref): return ref.get_ref() != null and ref.get_ref() != node)   # one that only moved comes in again
		_views.append(weakref(node))


func _can_blur() -> bool:
	if strength <= 0.0 or OS.get_environment("VS_BATTLE_DOF") == "0":
		return false
	if (renderer if renderer != "" else RenderingServer.get_current_rendering_method()) == "gl_compatibility":
		return false
	var main := get_node_or_null("/root/Main")
	return main == null or not "settings" in main or not main.settings is Dictionary or str(main.settings.get("quality", "max")) != "low"


# ---------------------------------------------------------------- the shared lens
static func lens_on(camera: Camera3D) -> CameraAttributesPractical:
	return camera.get_meta(LENS, {}).get("lens")


# What the picture uses with no overlay up: the camera's own attributes, else its world's.
static func _own_lens(camera: Camera3D) -> CameraAttributes:
	if camera.attributes != null or not camera.is_inside_tree():
		return camera.attributes
	var world := camera.get_world_3d()
	return world.camera_attributes if world != null else null


# The engine blurs by a fixed number of rendered pixels, so the amount grows with the picture: a 4K window looks as soft as
# a 1080 one. `strength` is the amount at 1080 rows.
static func amount_for(camera: Camera3D, strength_at_1080: float) -> float:
	var view := camera.get_viewport()
	if view == null:
		return 0.0
	var rows := float(view.get("size").y) * view.scaling_3d_scale
	return clampf(strength_at_1080 * rows / 1080.0, 0.0, 1.0)


static func _level_showing(on_cameras: Array) -> float:
	var top := 0.0
	for camera: Camera3D in on_cameras:
		for share: float in camera.get_meta(LENS, {}).get("levels", {}).values():
			top = maxf(top, share)
	return top


func _hold(camera: Camera3D) -> void:
	if not camera.has_meta(LENS):
		camera.set_meta(LENS, {"lens": CameraAttributesPractical.new(), "levels": {}})
	_held[camera.get_instance_id()] = true
	camera.get_meta(LENS, {})["levels"][get_instance_id()] = _level
	_send(camera)


func _let_go(id: int) -> void:
	_held.erase(id)
	var camera := instance_from_id(id) as Camera3D
	if camera == null or not camera.has_meta(LENS):
		return
	var levels: Dictionary = camera.get_meta(LENS, {})["levels"]
	levels.erase(get_instance_id())
	if not levels.is_empty():
		if camera.is_inside_tree():   # a scene on its way out has no picture left to size the blur for
			_send(camera)
		return
	# with no attributes of its own the server falls back to the world's, as it did before
	RenderingServer.camera_set_camera_attributes(camera.get_camera_rid(), camera.attributes.get_rid() if camera.attributes != null else RID())
	lens_sent.emit(camera, camera.attributes)
	camera.remove_meta(LENS)   # last: the lens must outlive its use on the server


func _let_go_all() -> void:
	for id in _held.keys():
		_let_go(id)


func _send(camera: Camera3D) -> void:
	var lens := lens_on(camera)
	var own := _own_lens(camera) as CameraAttributesPractical
	var pull := _shape(_level_showing([camera]))
	for property in CARRIED:   # an owner that takes its lens off meanwhile leaves the engine's own settings
		lens.set(property, own.get(property) if own != null else ClassDB.class_get_property_default_value(&"CameraAttributesPractical", property))
	var from_far := own != null and own.dof_blur_far_enabled   # the owner's own far blur is where the pull starts
	lens.dof_blur_far_enabled = from_far or pull > 0.0
	lens.dof_blur_far_distance = lerpf(own.dof_blur_far_distance, FOCUS_START, pull) if from_far else FOCUS_START
	lens.dof_blur_far_transition = lerpf(own.dof_blur_far_transition, FOCUS_RAMP, pull) if from_far else FOCUS_RAMP
	var rest := own.dof_blur_amount if own != null and (from_far or own.dof_blur_near_enabled) else 0.0
	lens.dof_blur_amount = lerpf(rest, maxf(rest, amount_for(camera, strength)), pull)
	RenderingServer.camera_set_camera_attributes(camera.get_camera_rid(), lens.get_rid())
	lens_sent.emit(camera, lens)


static func _kit() -> GDScript:
	return load("res://ui/theme/t3_kit.gd")
