extends SceneTree
# Issue 2217: a readable primary with a valid run but no profile must take the profile from the backup
# of the same save, and must never borrow a profile from a different save. A valid primary run is never
# overwritten by another save's run, even when the primary profile is malformed.
# Headless:
#   godot --headless --path godot --script res://campaign/test/profile_recovery_2217_test.gd
const Campaign := preload("res://campaign/campaign.gd")
var failures := 0


func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func campaign(path: String):
	var c = Campaign.new()
	assert(c.load_tables() == "")
	c.save_path = path
	c.persist_on = true
	c.fixed_clock = true
	return c


func read_json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func write_json(path: String, data) -> void:
	var f = FileAccess.open(path, FileAccess.WRITE)
	assert(f != null)
	f.store_string(JSON.stringify(data))
	f.close()


func drop_meta(path: String) -> void:
	var entry := read_json(path)
	entry.erase("meta")
	write_json(path, entry)


func run_save(path: String, battles: int) -> Dictionary:
	var c = campaign(path)
	c.META["renown"] = 42
	c.newRun("vex", "voidsworn")
	c.SAVED_RUN["stats"]["battles"] = battles
	c.persist_save()
	return read_json(path)


func profile_only(path: String, renown: int) -> Dictionary:
	var c = campaign(path)
	c.META["renown"] = renown
	c.persist_save(true)
	return read_json(path)


func _init() -> void:
	var tag := str(OS.get_process_id())

	# 1. Same run: the backup is one save behind the primary, so both copies carry this run.
	var same_run_path := "user://profile_recovery_2217_run_%s.json" % tag
	var a = campaign(same_run_path)
	a.META["renown"] = 271
	a.META["stats"]["wins"] = 3
	a.newRun("vex", "voidsworn")
	a.SAVED_RUN["stats"]["battles"] = 1
	a.persist_save()
	drop_meta(same_run_path)
	var first = campaign(same_run_path)
	first.persist_load()
	check(first.SAVED_RUN != null and int(first.SAVED_RUN["stats"]["battles"]) == 1,
		"a valid primary run survives when the primary lost its profile")
	check(int(first.META.get("renown", 0)) == 271 and int(first.META["stats"].get("wins", 0)) == 3,
		"the same-run backup supplies the missing renown and stats")

	# 2. Profile-only backup: the save written before this run started belongs to the same save too.
	var profile_path := "user://profile_recovery_2217_profile_%s.json" % tag
	var b = campaign(profile_path)
	b.META["renown"] = 314
	b.META["stats"]["wins"] = 5
	b.persist_save(true)
	b.newRun("vex", "voidsworn")
	drop_meta(profile_path)
	var second = campaign(profile_path)
	second.persist_load()
	check(second.SAVED_RUN != null and int(second.SAVED_RUN["fac"].length()) > 0,
		"a valid primary run survives when the backup is profile-only")
	check(int(second.META.get("renown", 0)) == 314 and int(second.META["stats"].get("wins", 0)) == 5,
		"a profile-only backup of the same save supplies the missing renown and stats")

	# 3. Different save: the backup carries another run, so its profile must never be borrowed.
	var diff_path := "user://profile_recovery_2217_diff_%s.json" % tag
	var c = campaign(diff_path)
	c.META["renown"] = 271
	c.newRun("vex", "voidsworn")
	c.persist_save()
	var good := read_json(diff_path)
	var primary := good.duplicate(true)
	primary.erase("meta")
	var backup := good.duplicate(true)
	backup["meta"]["renown"] = 9999
	backup["meta"]["stats"]["wins"] = 99
	backup["run"]["t0"] = float(good["run"]["t0"]) + 5000.0
	write_json(diff_path, primary)
	write_json(diff_path + ".bak", backup)
	var third = campaign(diff_path)
	third.persist_load()
	check(third.SAVED_RUN != null, "a primary run survives beside a backup from a different save")
	check(int(third.META.get("renown", 0)) != 9999 and int(third.META["stats"].get("wins", 0)) != 99,
		"a backup from a different save never lends its renown or stats")

	# 4. Regression: malformed string profile plus a valid backup holding a DIFFERENT run. The readable
	# primary run must be kept, and the other save's run must not replace it.
	var bad_string_path := "user://profile_recovery_2217_badstring_%s.json" % tag
	var d = campaign(bad_string_path)
	d.META["renown"] = 12
	d.newRun("vex", "voidsworn")
	d.SAVED_RUN["stats"]["battles"] = 2
	d.persist_save()
	var good4 := read_json(bad_string_path)
	var primary4 := good4.duplicate(true)
	primary4["meta"] = "corrupt"
	var backup4 := good4.duplicate(true)
	backup4["meta"]["renown"] = 9999
	backup4["meta"]["stats"]["wins"] = 99
	backup4["run"]["t0"] = float(good4["run"]["t0"]) + 5000.0
	backup4["run"]["stats"]["battles"] = 7
	write_json(bad_string_path, primary4)
	write_json(bad_string_path + ".bak", backup4)
	var fourth = campaign(bad_string_path)
	fourth.persist_load()
	check(fourth.SAVED_RUN != null and int(fourth.SAVED_RUN["stats"]["battles"]) == 2,
		"a malformed string profile never replaces the valid primary run with the backup run")
	check(int(fourth.META.get("renown", 0)) == 0 and int(fourth.META["stats"].get("wins", 0)) == 0,
		"a different save's profile is not borrowed onto a valid primary run")

	# 5. Regression: malformed dict profile plus a valid backup holding a DIFFERENT run. Same outcome.
	var bad_dict_path := "user://profile_recovery_2217_baddict_%s.json" % tag
	var e = campaign(bad_dict_path)
	e.META["renown"] = 21
	e.newRun("vex", "voidsworn")
	e.SAVED_RUN["stats"]["battles"] = 5
	e.persist_save()
	var good5 := read_json(bad_dict_path)
	var primary5 := good5.duplicate(true)
	primary5["meta"] = {"stats": "oops"}
	var backup5 := good5.duplicate(true)
	backup5["meta"]["renown"] = 9999
	backup5["meta"]["stats"]["wins"] = 99
	backup5["run"]["t0"] = float(good5["run"]["t0"]) + 5000.0
	backup5["run"]["stats"]["battles"] = 8
	write_json(bad_dict_path, primary5)
	write_json(bad_dict_path + ".bak", backup5)
	var fifth = campaign(bad_dict_path)
	fifth.persist_load()
	check(fifth.SAVED_RUN != null and int(fifth.SAVED_RUN["stats"]["battles"]) == 5,
		"a malformed dict profile never replaces the valid primary run with the backup run")
	check(int(fifth.META.get("renown", 0)) == 0 and int(fifth.META["stats"].get("wins", 0)) == 0,
		"a different save's profile is not borrowed onto a valid primary run (dict case)")

	# 6. Profile-only backup carrying a foreign identity: it is not proof of this save, so the profile
	# must not be borrowed and the valid primary run must survive.
	var foreign_path := "user://profile_recovery_2217_foreign_%s.json" % tag
	var primary6 := run_save(foreign_path, 3)
	primary6["meta"] = "corrupt"
	var backup6 := profile_only("user://profile_recovery_2217_foreign_src_%s.json" % tag, 777)
	backup6["run"]["t0"] = 12345.0
	backup6["run"]["fac"] = "corsair"
	backup6["run"]["admiral"] = "other"
	write_json(foreign_path, primary6)
	write_json(foreign_path + ".bak", backup6)
	var sixth = campaign(foreign_path)
	sixth.persist_load()
	check(sixth.SAVED_RUN != null and int(sixth.SAVED_RUN["stats"]["battles"]) == 3,
		"a profile-only backup with a foreign identity never replaces the valid primary run")
	check(int(sixth.META.get("renown", 0)) == 0,
		"a profile-only backup with a foreign identity lends no renown")

	# 7. Corrupt profile-only backup: nothing sound to borrow, so keep the valid primary run with the
	# default profile.
	var corrupt_path := "user://profile_recovery_2217_corrupt_%s.json" % tag
	var primary7 := run_save(corrupt_path, 4)
	primary7["meta"] = {"stats": "oops"}
	var backup7 := profile_only("user://profile_recovery_2217_corrupt_src_%s.json" % tag, 555)
	backup7["meta"] = "bad"
	write_json(corrupt_path, primary7)
	write_json(corrupt_path + ".bak", backup7)
	var seventh = campaign(corrupt_path)
	seventh.persist_load()
	check(seventh.SAVED_RUN != null and int(seventh.SAVED_RUN["stats"]["battles"]) == 4,
		"a valid primary run survives a corrupt profile-only backup")
	check(int(seventh.META.get("renown", 0)) == 0,
		"a corrupt profile-only backup lends no profile")

	# 8. A malformed (non-missing) profile still borrows from a same-run backup.
	var same_bad_path := "user://profile_recovery_2217_samebad_%s.json" % tag
	var h = campaign(same_bad_path)
	h.META["renown"] = 88
	h.META["stats"]["wins"] = 6
	h.newRun("vex", "voidsworn")
	h.SAVED_RUN["stats"]["battles"] = 6
	h.persist_save()
	var good8 := read_json(same_bad_path)
	var primary8 := good8.duplicate(true)
	primary8["meta"] = "corrupt"
	write_json(same_bad_path, primary8)
	var eighth = campaign(same_bad_path)
	eighth.persist_load()
	check(eighth.SAVED_RUN != null and int(eighth.SAVED_RUN["stats"]["battles"]) == 6,
		"the same-run backup still keeps the valid primary run")
	check(int(eighth.META.get("renown", 0)) == 88 and int(eighth.META["stats"].get("wins", 0)) == 6,
		"the same-run backup still supplies the profile for a malformed profile")

	# 9. Artoo (Nov 28 17:27 UTC): no readable primary, and the backup's run is a broken dictionary that still
	# carries identity fields. The backup is this slot's only profile, so recovery keeps it and Discard writes it
	# to both copies.
	var broken_path := "user://profile_recovery_2217_brokenbak_%s.json" % tag
	var k = campaign(broken_path)
	k.newRun("vex", "voidsworn")
	var entry9: Dictionary = JSON.parse_string(k.save_text())
	entry9["meta"]["renown"] = 53
	entry9["meta"]["stats"]["wins"] = 8
	entry9["run"] = {"t0": entry9["run"]["t0"], "fac": entry9["run"]["fac"], "admiral": entry9["run"]["admiral"], "fleet": []}
	var p9 := FileAccess.open(broken_path, FileAccess.WRITE)
	p9.store_string("{")
	p9.close()
	write_json(broken_path + ".bak", entry9)
	var ninth = campaign(broken_path)
	ninth.persist_load()
	ninth.titleScreen()
	check(Campaign.has_saved_run(broken_path), "an unreadable primary beside a broken backup run offers Continue")
	ninth.act("continueRun")
	check(ninth.modal_d is Dictionary and ninth.modal_d.get("kind") == "brokenRun",
		"a broken backup run dictionary with identity fields offers Discard")
	check(int(ninth.META.get("renown", 0)) == 53 and int(ninth.META["stats"].get("wins", 0)) == 8,
		"the backup profile is recovered even though its broken run carries identity fields")
	ninth.act("discardBrokenRun")
	for suffix in ["", ".bak"]:
		var copy: String = broken_path + suffix
		var reloaded = campaign(copy)
		reloaded.load_save_text(FileAccess.get_file_as_string(copy))
		check(reloaded.SAVED_RUN == null and int(reloaded.META.get("renown", 0)) == 53
			and int(reloaded.META["stats"].get("wins", 0)) == 8,
			"Discard keeps the recovered profile in the " + ("primary" if suffix.is_empty() else "backup"))

	# 10. Artoo (Nov 28 17:57 UTC): the primary kept its run but lost its profile, and the same-run backup
	# restored it. The next save must not copy the profile-less primary over the good backup before the
	# replacement is on disk: force the primary write to fail, then reload and the 271 renown must survive.
	var fail_path := "user://profile_recovery_2217_writefail_%s.json" % tag
	var m = campaign(fail_path)
	m.META["renown"] = 271
	m.newRun("vex", "voidsworn")
	m.SAVED_RUN["stats"]["battles"] = 1
	m.persist_save()
	m.SAVED_RUN["stats"]["battles"] = 2
	m.persist_save()
	var run10: String = str(read_json(fail_path)["run"]["t0"])
	drop_meta(fail_path)
	var tenth = campaign(fail_path)
	tenth.persist_load()
	check(int(tenth.META.get("renown", 0)) == 271, "the same-run backup restores 271 renown before the failed save")
	DirAccess.make_dir_absolute(ProjectSettings.globalize_path(fail_path + ".tmp"))   # the primary's temp file cannot open
	tenth.SAVED_RUN["stats"]["battles"] = 3
	tenth.persist_save()
	check(not tenth.last_save_ok, "the forced primary write failure is reported")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fail_path + ".tmp"))
	var bak10 := read_json(fail_path + ".bak")
	check(bak10.get("meta") is Dictionary and int(bak10["meta"].get("renown", 0)) == 271,
		"the profile-less primary never replaced the complete backup")
	var after = campaign(fail_path)
	after.persist_load()
	check(int(after.META.get("renown", 0)) == 271 and after.SAVED_RUN != null and str(after.SAVED_RUN["t0"]) == run10,
		"after the failed save a reload keeps 271 renown and the same run")
	after.persist_save()
	check(after.last_save_ok and int(read_json(fail_path)["meta"].get("renown", 0)) == 271,
		"the next good save writes the recovered profile back to the primary")

	print("profile recovery: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
