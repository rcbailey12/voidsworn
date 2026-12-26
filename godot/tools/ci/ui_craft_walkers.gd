extends RefCounted
## Shared checks for built UI trees. Works on detached fixtures as well as live screens.


static func check_pills(root: Node, issues: Array) -> void:
	_walk_pills(root, issues, false)


static func _walk_pills(node: Node, issues: Array, inside: bool) -> void:
	if node.is_queued_for_deletion():
		return
	var pill := bool(node.get_meta("t3_e3_pill", false))
	if pill:
		if inside:
			issues.append("%s: pill inside a pill" % node.name)
		if str(node.get_meta("t3_pill_tone", "")) in ["act", "ember"]:
			issues.append("%s: ember is reserved for actions" % node.name)
	if (inside or pill) and node is Control:
		for state in ["hover", "pressed", "hover_pressed"]:
			if node.has_theme_stylebox_override(state):
				issues.append("%s: display pill has a %s style" % [node.name, state])
		# A figure-only chip is legal. An existing caption must be a short label.
		if node is Label and node.name == &"PillCaption":
			var caption: String = node.text.strip_edges()
			var words := caption.replace("\t", " ").replace("\n", " ").split(" ", false)
			if words.is_empty() or words.size() > 4 or caption.ends_with("."):
				issues.append("PillCaption needs 1 to 4 words and no full stop: '%s'" % caption)

	if node is HBoxContainer or node is HFlowContainer or node is GridContainer:
		_check_rows(node, issues)
	for child in node.get_children():
		_walk_pills(child, issues, inside or pill)


static func _check_rows(node: Container, issues: Array) -> void:
	var count := 0
	var column := 0
	var row_y := 0.0
	for child in node.get_children():
		if child.is_queued_for_deletion() or not (child is Control and child.visible):
			continue
		if node is GridContainer and column % node.columns == 0:
			count = 0
		elif node is HFlowContainer and child.position.y != row_y:
			count = 0
			row_y = child.position.y
		column += 1
		if child.get_meta("t3_e3_pill", false):
			count += 1
			if count == 4:
				issues.append("%s: more than three pills in one row" % node.name)


static func check_one_primary(root: Node, issues: Array) -> void:
	if root is CanvasItem and root.is_inside_tree() and not root.is_visible_in_tree():
		return
	_walk_primary(root, root, {}, issues)


static func _walk_primary(node: Node, layer: Node, first: Dictionary, issues: Array) -> void:
	if node.is_queued_for_deletion():
		return
	if (node is CanvasItem or node is Window or node is CanvasLayer) and not node.visible:
		return
	# ModalFocus.attach puts an internal child on the actual dialog panel.
	# A footer tagged modal_actions is only a row within that same layer.
	if node is Window or node.has_node("modal_focus") or node.get_meta("modal", false):
		layer = node
	if node is Control and node.get_meta("kit_sound", "") == "primary":
		if not ("disabled" in node and node.disabled):
			if first.has(layer):
				issues.append("%s: multiple enabled primary actions (%s, %s)" % [layer.name, first[layer], node.name])
			else:
				first[layer] = node.name
	for child in node.get_children():
		_walk_primary(child, layer, first, issues)
