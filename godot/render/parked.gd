extends RefCounted
# Issue 4274: has the scene this node belongs to been left? Leaving a battle switches it off (PROCESS_MODE_DISABLED) and
# keeps it in the tree while main.gd frees it in slices (issue 1519), so its awaits still wake and must stop there. Out of
# the tree counts as left too.
# A paused tree is not a left scene. can_process() is false for both, so load loops that asked it gave up for good when F9
# opened a note. "not can_process() and not paused" is wrong as well: it misses a battle parked while a note is open.


static func is_parked(n: Node) -> bool:
	if n == null or not n.is_inside_tree():
		return true
	while n != null and n.process_mode == Node.PROCESS_MODE_INHERIT:
		n = n.get_parent()
	return n != null and n.process_mode == Node.PROCESS_MODE_DISABLED
