extends RefCounted
# Issue 3063 (Neon implementation block review, Dec 6): one place that turns a picture shader into its MultiMesh batch
# shader, for fx_gas_batch.gd and fx_flipbook_batch.gd. Every edit is an exact text match: each per-picture uniform
# declaration line must be in the source exactly once, and so must the anchor the batch's varyings go in front of and
# "void vertex() {". Anything missing is named in one error and the result is empty, so the batch turns itself off and
# its pictures draw as before (fx_director_check fails on it). No pattern search, so nothing is matched by accident.

const VERTEX := "void vertex() {"


# src with every line in decls taken out, block put in front of anchor, and prologue at the top of vertex().
# Empty when the source does not match; with loud the missing pieces are named in one push_error.
static func make(src: String, label: String, decls: PackedStringArray, anchor: String, block: String, prologue: String,
		loud := true) -> String:
	var missing := PackedStringArray()
	for d in decls:
		if src.count(d) != 1:
			missing.append(d)
	for t in [anchor, VERTEX]:
		if src.count(t) != 1:
			missing.append(t)
	if not missing.is_empty():
		if loud:
			push_error("Issue 3063: %s batch is off, its shader no longer has exactly one of: %s" % [label, " | ".join(missing)])
		return ""
	var code := src
	for d in decls:
		code = code.replace(d, "")
	code = code.replace(anchor, block + "\n" + anchor)
	return code.replace(VERTEX, VERTEX + "\n" + prologue)
