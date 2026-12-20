extends RefCounted
# Test and bench only (issue 4183). Every effect picture on screen, wherever it hangs: under the effects node, or on the
# hull or wreck piece it rides (fx.attach_picture). A check that looks under the effects node alone misses the second kind,
# so its "nothing was drawn" would pass for the wrong reason.


static func all(fx) -> Array:
	var out: Array = fx.get_children()
	for entry: Dictionary in fx.dstate.get("core_attached_pics", []):
		var mi := (entry["mi"] as WeakRef).get_ref() as MeshInstance3D
		if is_instance_valid(mi) and mi.is_inside_tree() and int(mi.get_meta("pic_gen", 0)) == int(entry["gen"]) and not out.has(mi):
			out.append(mi)
	# baked death cards on a wreck piece are its own children, not pooled (fx_death_vfx._spawn_card)
	for wreck: Dictionary in fx.dstate.get("wrecks", []):
		for piece in wreck.get("nodes", []):
			if not is_instance_valid(piece):
				continue
			for card: Node in piece.get_children():
				if card is MeshInstance3D and card.has_meta("fx_picture_kind") and not out.has(card):
					out.append(card)
	return out


static func named(fx, node_name: String) -> Node:
	for n: Node in all(fx):
		if String(n.name) == node_name:
			return n
	return null
