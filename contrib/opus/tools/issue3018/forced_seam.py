# Issue 3018 run 8: write godot/fx/test/_forced_seam.gd, a copy of death_seam_check.gd that can force the joint the kill
# opens (FORCE_J=<index of the crosswise joints>) and change the ship id that seeds the tear (SEED_ID=<any text>), and
# with SEAM_DBG=1 prints each inside triangle left outside its piece. Delete the copy after use; never commit it.
#   python3 contrib/opus/tools/issue3018/forced_seam.py
#   FORCE_J=1 SEED_ID=s3 godot --headless --path godot --script res://fx/test/_forced_seam.gd -- <export>/B22_11.glb
src = 'godot/fx/test/death_seam_check.gd'
s = open(src).read()
s = s.replace('	fx.add_ship("a16", holder, info)\n	var s = fx.ship("a16")\n', '''	var sid := OS.get_environment("SEED_ID") if OS.get_environment("SEED_ID") != "" else "a16"
	fx.add_ship(sid, holder, info)
	var s = fx.ship(sid)
	var fj := OS.get_environment("FORCE_J")
	if fj != "":
		var seams_t: Array = s.hull.seams.filter(func(q): return not q.has("span"))
		print("DEATH_SEAM forced joint ", fj, " of ", seams_t.size(), " at ", seams_t[int(fj)]["at"])
		s.set_meta("last_hit", [seams_t[int(fj)]["at"]])
''', 1)
s = s.replace('fx.death("a16", "big")', 'fx.death(sid, "big")').replace('fx.remove_ship("a16")', 'fx.remove_ship(sid)')
s = s.replace('				if bad: outside += 1\n', '''				if bad:
					outside += 1
					if OS.get_environment("SEAM_DBG") != "": print("BADTRI piece ", pi, " ", (v[idx[t]] + v[idx[t + 1]] + v[idx[t + 2]]) / 3.0)
''', 1)
assert 'FORCE_J' in s and 'BADTRI' in s and 'fx.death(sid' in s
open('godot/fx/test/_forced_seam.gd', 'w').write(s)
