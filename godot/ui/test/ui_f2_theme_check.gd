extends SceneTree
# Issue #3531 run 1: headless verification of the shared UI-F2 authored 9-patch theme kit.
# Checks:
#   1. All 25 authored PNGs in godot/ui/theme/ui_f2/ exist, load non-null, and import lossless with mipmaps off.
#   2. Both UiF2Theme.build_theme(1.0 / 1.333) and ui_f2_theme.tres expose all 9 semantic type variations:
#      UiF2Panel, UiF2Trough, UiF2BtnPrimary, UiF2BtnSecondary, UiF2BtnCta,
#      UiF2TabActive, UiF2TabInactive, UiF2Tooltip, UiF2Modal.
#   3. Every StyleBoxTexture has valid 9-patch margins and expand regions, all 5 button states
#      (normal, hover, pressed, focus, disabled) exist, and focus ring has draw_center=false with expand > 0.
#   4. Pixel-level verification of UI-F2 visual invariants (left orange bar + dark center on primary,
#      symmetric dual orange caps + dark center on CTA, recessed trough darker than panel, clear focus center).
#   5. Contrast/readability constants meet RULEBOOK 9.4 (>= 4.5:1) and font sizes stay >= UiScale.MIN_TEXT (17 px).
# Run: godot --headless --path godot --script res://ui/test/ui_f2_theme_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")

var fails := 0


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _initialize() -> void:
	GUARD.arm(self, "ui_f2_theme_check")
	_run.call_deferred()


func _validate_stylebox(sb: StyleBox, label: String, expect_center := true, expect_expand := false) -> StyleBoxTexture:
	if not (sb is StyleBoxTexture):
		check(false, "%s is StyleBoxTexture (got %s)" % [label, str(sb)])
		return null
	var sbt := sb as StyleBoxTexture
	if sbt.texture == null:
		check(false, "%s has non-null authored Texture2D" % label)
		return null
	var sz := sbt.texture.get_size()
	var margins_ok := (
		sbt.texture_margin_left > 0.0
		and sbt.texture_margin_top > 0.0
		and sbt.texture_margin_right > 0.0
		and sbt.texture_margin_bottom > 0.0
		and (sbt.texture_margin_left + sbt.texture_margin_right) < sz.x
		and (sbt.texture_margin_top + sbt.texture_margin_bottom) < sz.y
	)
	if not margins_ok:
		check(false, "%s 9-patch margins fit texture %s (L=%.1f T=%.1f R=%.1f B=%.1f)" % [
			label, str(sz), sbt.texture_margin_left, sbt.texture_margin_top,
			sbt.texture_margin_right, sbt.texture_margin_bottom])
	if sbt.draw_center != expect_center:
		check(false, "%s draw_center is %s (got %s)" % [label, str(expect_center), str(sbt.draw_center)])
	if expect_expand:
		var exp_ok := (
			sbt.expand_margin_left > 0.0
			and sbt.expand_margin_top > 0.0
			and sbt.expand_margin_right > 0.0
			and sbt.expand_margin_bottom > 0.0
		)
		if not exp_ok:
			check(false, "%s focus expand margins are positive" % label)
	return sbt


func _check_theme(th: Theme, tag: String, k: float) -> void:
	var panel_vars := [UiF2.VAR_PANEL, UiF2.VAR_TROUGH, UiF2.VAR_TOOLTIP, UiF2.VAR_MODAL]
	var btn_vars := [
		UiF2.VAR_BTN_PRIMARY,
		UiF2.VAR_BTN_SECONDARY,
		UiF2.VAR_BTN_CTA,
		UiF2.VAR_TAB_ACTIVE,
		UiF2.VAR_TAB_INACTIVE,
	]
	var before := fails
	for pv in panel_vars:
		check(th.get_type_variation_base(pv) == &"PanelContainer", "%s: %s derives from PanelContainer" % [tag, str(pv)])
		_validate_stylebox(th.get_stylebox("panel", pv), "%s:%s.panel" % [tag, str(pv)], true, false)
	_validate_stylebox(th.get_stylebox("panel", &"PanelContainer"), "%s:PanelContainer.panel" % tag, true, false)
	_validate_stylebox(th.get_stylebox("panel", &"TooltipPanel"), "%s:TooltipPanel.panel" % tag, true, false)

	var min_font_px := UiScale.px(float(UiScale.MIN_TEXT), k)
	for bv in btn_vars:
		check(th.get_type_variation_base(bv) == &"Button", "%s: %s derives from Button" % [tag, str(bv)])
		var seen := {}
		for st_raw in UiF2.BUTTON_STATES:
			var st := str(st_raw)
			var is_focus := (st == "focus")
			var sbt := _validate_stylebox(
				th.get_stylebox(st, bv),
				"%s:%s.%s" % [tag, str(bv), st],
				not is_focus,
				is_focus
			)
			if sbt != null and not is_focus:
				seen[sbt.texture] = true
		check(seen.size() == 4, "%s: %s has 4 distinct state PNGs (normal/hover/pressed/disabled, got %d)" % [tag, str(bv), seen.size()])
		var fs := th.get_font_size("font_size", bv)
		check(fs >= min_font_px, "%s: %s font size %d >= %d px floor" % [tag, str(bv), fs, min_font_px])
		if bv == UiF2.VAR_BTN_CTA:
			var cta_sb := th.get_stylebox("normal", bv) as StyleBoxTexture
			check(cta_sb != null and is_equal_approx(cta_sb.texture_margin_left, cta_sb.texture_margin_right),
				"%s: UiF2BtnCta has symmetric left/right 9-patch margins for dual caps" % tag)
		elif bv == UiF2.VAR_BTN_PRIMARY or bv == UiF2.VAR_TAB_ACTIVE:
			var pri_sb := th.get_stylebox("normal", bv) as StyleBoxTexture
			check(pri_sb != null and pri_sb.texture_margin_left > pri_sb.texture_margin_right,
				"%s: %s protects left ember bar and tight ombre in left 9-patch slice" % [tag, str(bv)])
	check(fails == before, "%s: all 9 semantic variations and StyleBoxTextures valid" % tag)


func _sample_img(file_name: String) -> Image:
	var path := UiF2.ART_DIR + file_name
	return Image.load_from_file(ProjectSettings.globalize_path(path))


func _run() -> void:
	# 1. Authored PNG assets + crisp import settings (compress/mode=0, mipmaps/generate=false)
	var specs: Dictionary = UiF2.asset_specs()
	check(specs.size() == 25, "UI-F2 kit defines 25 authored 9-patch PNG assets (got %d)" % specs.size())
	var bad_imports := []
	var bad_loads := []
	var kit := UiF2.new()
	for fname in specs:
		var path := UiF2.ART_DIR + str(fname)
		if not FileAccess.file_exists(path):
			bad_loads.append(str(fname) + " (missing)")
			continue
		var tex: Texture2D = kit.texture(str(fname))
		if tex == null or tex.get_width() < 48 or tex.get_height() < 48:
			bad_loads.append(str(fname) + " (invalid tex)")
		var ip := path + ".import"
		if not FileAccess.file_exists(ip):
			bad_imports.append(str(fname) + " (no .import)")
		else:
			var txt := FileAccess.get_file_as_string(ip)
			if not txt.contains("mipmaps/generate=false") or not txt.contains("compress/mode=0"):
				bad_imports.append(str(fname) + " (needs compress/mode=0 and mipmaps/generate=false)")
	check(bad_loads.is_empty(), "all 25 authored PNGs load non-null with valid sizes: %s" % str(bad_loads))
	check(bad_imports.is_empty(), "all 25 .png.import files disable mipmaps and use lossless compression: %s" % str(bad_imports))

	# 2. Validate build_theme at 1080p (k=1.0), 1440p (k=1.333), and saved .tres
	var th_1080 := UiF2.build_theme(1.0)
	var th_1440 := UiF2.build_theme(4.0 / 3.0)
	_check_theme(th_1080, "build_theme(1.0)", 1.0)
	_check_theme(th_1440, "build_theme(1.333)", 4.0 / 3.0)
	check(ResourceLoader.exists(UiF2.THEME_TRES_PATH), "ui_f2_theme.tres exists")
	var th_tres := ResourceLoader.load(UiF2.THEME_TRES_PATH) as Theme
	check(th_tres != null, "ui_f2_theme.tres loads as Theme")
	if th_tres != null:
		_check_theme(th_tres, "ui_f2_theme.tres", 1.0)

	# 3. Pixel-level verification of Ryan's locked UI-F2 visual contract
	var img_panel := _sample_img("panel_obsidian.png")
	var img_trough := _sample_img("trough_obsidian.png")
	var img_pri := _sample_img("btn_primary_normal.png")
	var img_sec := _sample_img("btn_secondary_normal.png")
	var img_cta := _sample_img("btn_cta_normal.png")
	var img_focus := _sample_img("focus_ring.png")

	var panel_center := img_panel.get_pixel(img_panel.get_width() / 2, img_panel.get_height() / 2)
	var trough_center := img_trough.get_pixel(img_trough.get_width() / 2, img_trough.get_height() / 2)
	check(UiF2.relative_luminance(trough_center) < UiF2.relative_luminance(panel_center),
		"recessed trough well is darker than outer smoked-obsidian panel")

	var pri_left := img_pri.get_pixel(3, img_pri.get_height() / 2)
	var pri_center := img_pri.get_pixel(img_pri.get_width() / 2, img_pri.get_height() / 2)
	check(pri_left.r > 0.85 and pri_left.r > pri_left.g and pri_left.g > pri_left.b,
		"primary button has bold warm-orange left bar (rgb=%.2f,%.2f,%.2f)" % [pri_left.r, pri_left.g, pri_left.b])
	check(UiF2.contrast_ratio(UiF2.TEXT_BRIGHT, pri_center) >= 10.0,
		"primary button ember ombre fades to dark obsidian before center text (contrast %.2f:1)" % UiF2.contrast_ratio(UiF2.TEXT_BRIGHT, pri_center))

	var sec_left := img_sec.get_pixel(3, img_sec.get_height() / 2)
	var sec_center := img_sec.get_pixel(img_sec.get_width() / 2, img_sec.get_height() / 2)
	check((sec_left.r - sec_left.b) < 0.25,
		"secondary button left edge is muted steel/dim-amber, not glowing orange (r-b=%.2f)" % (sec_left.r - sec_left.b))
	check(UiF2.contrast_ratio(UiF2.TEXT_PRIMARY, sec_center) >= 10.0,
		"secondary button holds >= 10:1 text contrast on center glass (%.2f:1)" % UiF2.contrast_ratio(UiF2.TEXT_PRIMARY, sec_center))

	var cta_left := img_cta.get_pixel(3, img_cta.get_height() / 2)
	var cta_right := img_cta.get_pixel(img_cta.get_width() - 4, img_cta.get_height() / 2)
	var cta_center := img_cta.get_pixel(img_cta.get_width() / 2, img_cta.get_height() / 2)
	check(cta_left.r > 0.85 and cta_right.r > 0.85 and absf(cta_left.r - cta_right.r) < 0.05,
		"dual-cap CTA bar has matching glowing warm-orange left and right caps")
	check(UiF2.contrast_ratio(UiF2.TEXT_BRIGHT, cta_center) >= 10.0,
		"dual-cap CTA center stays dark smoked obsidian for white text (contrast %.2f:1)" % UiF2.contrast_ratio(UiF2.TEXT_BRIGHT, cta_center))

	var focus_center := img_focus.get_pixel(img_focus.get_width() / 2, img_focus.get_height() / 2)
	var focus_edge := img_focus.get_pixel(img_focus.get_width() / 2, 2)
	check(focus_center.a < 0.01 and focus_edge.a > 0.85,
		"focus ring PNG has transparent center and crisp opaque perimeter")

	# 4. Palette & WCAG 4.5:1 readability contract (RULEBOOK 9.4 and 9.5)
	check(UiF2.SHIELD_GLACIER == GS.GLACIER, "SHIELD_GLACIER matches RULEBOOK 9.5 Glacier (#92b8e8)")
	check(UiF2.EMBER == GS.MAP_EMBER, "EMBER matches RULEBOOK 9.1 ember accent (#ff8a3a)")
	for bg_name in {"OBSIDIAN_BG": UiF2.OBSIDIAN_BG, "OBSIDIAN_TOP": UiF2.OBSIDIAN_TOP, "TROUGH_BG": UiF2.TROUGH_BG, "TOOLTIP_BG": UiF2.TOOLTIP_BG, "MODAL_BG": UiF2.MODAL_BG}:
		var bg: Color = {"OBSIDIAN_BG": UiF2.OBSIDIAN_BG, "OBSIDIAN_TOP": UiF2.OBSIDIAN_TOP, "TROUGH_BG": UiF2.TROUGH_BG, "TOOLTIP_BG": UiF2.TOOLTIP_BG, "MODAL_BG": UiF2.MODAL_BG}[bg_name]
		var r_pri := UiF2.contrast_ratio(UiF2.TEXT_PRIMARY, bg)
		var r_sec := UiF2.contrast_ratio(UiF2.TEXT_SECONDARY, bg)
		var r_mut := UiF2.contrast_ratio(UiF2.TEXT_MUTED, bg)
		check(r_pri >= 12.0 and r_sec >= 8.5 and r_mut >= 4.5,
			"palette contrast on %s passes RULEBOOK 9.4 (pri=%.2f, sec=%.2f, muted=%.2f)" % [bg_name, r_pri, r_sec, r_mut])
	var r_dis := UiF2.contrast_ratio(UiF2.TEXT_DISABLED, UiF2.OBSIDIAN_BG)
	check(r_dis >= 4.5, "disabled ink holds >= 4.5:1 readability on obsidian (%.2f:1)" % r_dis)

	# 5. Live SceneTree control binding smoke test (theme_type_variation + helper methods)
	var holder := Control.new()
	holder.theme = th_1080
	root.add_child(holder)
	for pv in [UiF2.VAR_PANEL, UiF2.VAR_TROUGH, UiF2.VAR_TOOLTIP, UiF2.VAR_MODAL]:
		var p := PanelContainer.new()
		p.theme_type_variation = pv
		holder.add_child(p)
		var resolved := p.get_theme_stylebox("panel")
		check(resolved is StyleBoxTexture and (resolved as StyleBoxTexture).texture != null,
			"live PanelContainer resolves variation %s to authored StyleBoxTexture" % str(pv))
	for role in ["primary", "secondary", "cta", "tab_active", "tab_inactive"]:
		var b := Button.new()
		b.text = role.to_upper()
		UiF2.style_button(b, role, 1.0)
		holder.add_child(b)
		var ok_states := true
		for st_raw in UiF2.BUTTON_STATES:
			var st := str(st_raw)
			var sb := b.get_theme_stylebox(st)
			if not (sb is StyleBoxTexture) or (sb as StyleBoxTexture).texture == null:
				ok_states = false
		check(ok_states and b.focus_mode == Control.FOCUS_ALL,
			"live Button styled via UiF2Theme.style_button(%s) resolves all 5 states with keyboard focus" % role)
	holder.queue_free()
	await process_frame

	print("%s: ui_f2_theme_check (%d checks failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
