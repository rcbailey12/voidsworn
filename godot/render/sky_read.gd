extends RefCounted
# One manifest panorama read shared by title and battle. Its Thread keeps a stuck read out of the hull worker pool.
static var _read: Thread
static var _path := ""
static var _retired := false


static func prefetch(path: String, tree: SceneTree) -> void:
	if _read != null or path.is_empty() or ResourceLoader.has_cached(path) or not ResourceLoader.exists(path):
		return
	var read := Thread.new()
	# ResourceLoader.load() uses the current thread here. Inside WorkerThreadPool it would spawn another pool task.
	if read.start(ResourceLoader.load.bind(path)) != OK:
		return
	_read = read
	_path = path
	if not tree.root.tree_exiting.is_connected(_finish_on_exit):
		tree.root.tree_exiting.connect(_finish_on_exit, CONNECT_ONE_SHOT)


static func pending(path := "") -> bool:
	return _read != null and not _retired and (path.is_empty() or path == _path)


static func reading() -> bool:
	return _read != null and _read.is_alive()


static func retired(path: String) -> bool:
	return _retired and path == _path


static func texture_now(path: String) -> Texture2D:
	if path.is_empty() or retired(path):
		return null
	if pending(path):
		return null if reading() else _take()
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


static func retire(tree: SceneTree) -> void:
	_retired = true
	var reap := _reap.bind(tree)
	if not tree.process_frame.is_connected(reap):
		tree.process_frame.connect(reap)


static func _reap(tree: SceneTree) -> void:
	if _retired:
		if reading():
			return
		clear_static()
	tree.process_frame.disconnect(_reap.bind(tree))


static func clear_static() -> void:
	# Do not block the quit handler. The root's exit collects any read that finishes after this.
	if _read != null and not reading():
		_take()


static func _take() -> Texture2D:
	var texture := _read.wait_to_finish() as Texture2D
	_read = null
	_path = ""
	_retired = false
	return texture


static func _finish_on_exit() -> void:
	# Godot has drained ResourceLoader before freeing the SceneTree. Join the thread before dropping its result.
	if _read != null:
		_take()
