'use strict';
// Standing checks for the consolidated UI specification (contrib/opus/briefs/ui_spec.md, issue #231, FINDINGS R136).
// Node 18+, no dependencies. Run by run_all_checks.js (every *_tests.js in this folder).
// These are code-structure checks, not numeric gates: they keep the one scale law one law, keep the battle focus ring
// visible, and keep text at or above the stated floor. The values themselves are provisional until the U-A captures.
const fs = require('fs');
const path = require('path');
const ROOT = path.resolve(__dirname, '../../..');
const diff = require('./ui_constants_diff.js');
// Issue 2091: Ryan's Windows checkout can hold these files with CRLF line endings, so a raw "\n" pattern fails there
// and every lane job ends unverified. Normalize "\r\n" to "\n" at the one place these checks read a file.
const normalizeEol = s => s.replace(/\r\n/g, '\n');
const read = (f, root = ROOT) => normalizeEol(fs.readFileSync(path.join(root, f), 'utf8'));
let pass = 0, fail = 0;
function check(ok, what) { if (ok) pass++; else { fail++; console.log('FAIL ' + what); } }

// Issue 2091: exercise the same read helper with a CRLF fixture independent of the game's settings code.
// The raw bytes miss a newline-anchored pattern (the Windows failure), and read() passes it.
{
  const os = require('os');
  const src = 'extends Node\n\nfunc _ready() -> void:\n\tpass\n';
  const name = `ui-spec-crlf-${process.pid}-${Date.now()}.gd`;
  const tmp = path.join(os.tmpdir(), name);
  fs.writeFileSync(tmp, src.replace(/\n/g, '\r\n'));
  const raw = fs.readFileSync(tmp, 'utf8');
  let viaRead = '';
  try { viaRead = read(name, os.tmpdir()); } finally { fs.rmSync(tmp, { force: true }); }
  const anchored = /func _ready\(\) -> void:\n\tpass/;
  check(!anchored.test(raw), 'a CRLF copy misses a newline-anchored check on its raw bytes (issue 2091)');
  check(viaRead === src && anchored.test(viaRead), 'read() normalizes \\r\\n to \\n, so a CRLF checkout passes the same check (issue 2091)');
}

const LAW = 'godot/ui/ui_scale.gd';
const law = read(LAW);
const K_MAX = +(/const K_MAX := ([\d.]+)/.exec(law) || [])[1];
const K_MIN = +(/const K_MIN := ([\d.]+)/.exec(law) || [])[1];
const MIN_TEXT = +(/const MIN_TEXT := (\d+)/.exec(law) || [])[1];
check(/const DESIGN_HEIGHT := 1080\.0/.test(law), 'ui_scale.gd keeps the 1080 design height');
check(K_MIN === 0.6 && K_MAX === 2.2, `ui_scale.gd floor and ceiling are the spec's provisional 0.6 and 2.2 (got ${K_MIN}, ${K_MAX}); change ui_spec.md 4.1 with them`);
check(MIN_TEXT === 17, `ui_scale.gd text floor is RULEBOOK 9.4's 17 (got ${MIN_TEXT}); change ui_spec.md 4.3 with it`);

// 1. one law: no screen keeps its own height / 1080 clamp
const files = diff.godotFiles();
for (const f of files) {
  if (f === LAW) continue;
  const t = read(f);
  const own = /(?:size\.y|vs\.y|\.y)\s*\/\s*1080(?:\.0)?/.test(t) && /clamp/.test(t);
  check(!own, `${f} has its own window-height scale law; use ui_scale.gd k_for() (ui_spec.md 4.1)`);
}
// 2. every screen that sizes text reads the shared law
// Issue 4084 retired godot/main/campaign_fallback_ui.gd (campaign_ui.gd ships in every build).
const USERS = ['godot/ui/battle/hud.gd', 'godot/main/title.gd', 'godot/ui/campaign/campaign_ui.gd',
  'godot/ui/career/career_screen.gd', 'godot/ui/career/rename_dialog.gd', 'godot/main/load_screen.gd'];
for (const f of USERS) check(/ui\/ui_scale\.gd/.test(read(f)) && /k_for\(/.test(read(f)), `${f} reads the shared scale law (ui_scale.gd k_for)`);
check(!/clamp\(ui\.k/.test(read('godot/ui/campaign/map3d.gd')), 'map3d.gd labels follow ui.k without a second clamp');
check(/set_player\(settings\.get\("ui_scale", 1\.0\)\)/.test(read('godot/main/main.gd')), 'main.gd hands the player UI scale to ui_scale.gd, a missing key reading 1.0 (ui_spec.md 4.4)');

// 2b. issue 546 (the A2 sweep row): the settings screen offers UI scale and Reduce motion, with the spec's defaults, and
// an old settings.json without either key keeps those defaults (main.gd loads the file key by key over its defaults).
{
  const mg = read('godot/main/main.gd');
  const defs = (/var settings := \{([^}]*)\}/.exec(mg) || [])[1] || '';
  check(/"ui_scale": 1\.0/.test(defs), 'main.gd default ui_scale is Normal 1.0 (ui_spec.md 4.4, 7.5)');
  check(/"reduce_motion": false/.test(defs), 'main.gd default reduce_motion is off (ui_spec.md 7.5, 7.6)');
  check(/var saved := PlayerSettings\.read_saved\(\)\n\s*for k in saved:\n\s*settings\[k\] = saved\[k\]/.test(mg), 'main.gd overlays saved settings key by key over the defaults, so an old file without ui_scale or reduce_motion still reads 1.0 and off');
  check(/b\.reduce_motion = bool\(settings\.get\("reduce_motion", false\)\)/.test(mg), 'main.gd gives the battle the reduce_motion setting (a missing key reads off)');
  const ti = read('godot/main/title.gd');
  // Issue 1217: Settings is built from SETTINGS_LAYOUT (sections and rows) and SETTINGS_CHOICES (the choice lists).
  check(/"ui_scale": \[\[0\.9, "Small"\], \[1\.0, "Normal"\], \[1\.15, "Large"\], \[1\.3, "Larger"\]\]/.test(ti) && /\["choice", "UI scale", "ui_scale"\]/.test(ti), 'title Settings offers UI scale as Small 0.9, Normal 1.0, Large 1.15, Larger 1.3 (ui_spec.md 4.4)');
  check(/\["toggle", "Reduce motion", "reduce_motion"\]/.test(ti), 'title Settings offers Reduce motion as a switch (ui_spec.md 7.6)');
  check(/\["Comfort", \d, \[\["toggle", "Reduce motion", "reduce_motion"\], \["toggle", "Reduce flashing", "reduce_flashing"\]/.test(ti), 'the two new entries sit in the same Settings list as Reduce flashing (issue 546)');
  check(/if key == "ui_scale":\n(\s*[^\n]*\n)?\s*_rebuild\(\)/.test(ti), 'changing UI scale rebuilds the title screen at once (ui_spec.md 4.4)');
  check(/func _settings\(\)[\s\S]*?ScrollContainer\.new\(\)[\s\S]*?Kit\.action_bar\(/.test(ti), 'the Settings list scrolls inside its panel and Done sits in the action bar below it, so Done stays reachable at the larger UI scales');
  const bt = read('godot/scenes/battle/battle.gd');
  check(/items\.append\(\["Reduce motion: %s"/.test(bt) && /"opt", "motion"/.test(bt), 'the battle menu offers Reduce motion in the comfort subset (ui_spec.md 7.6)');
  check(/items\.append\(\["UI scale: %s"/.test(bt) && /"opt", "uiscale"/.test(bt), 'the battle menu offers UI scale in the comfort subset (ui_spec.md 4.4)');
  check(/reduce_motion = not reduce_motion/.test(bt) && /option_changed\.emit\("reduce_motion", reduce_motion\)/.test(bt), 'the battle menu switch writes reduce_motion through option_changed');
  check(/UiScale\.set_player\(v\)/.test(bt) && /option_changed\.emit\("ui_scale", v\)/.test(bt), 'the battle menu switch writes ui_scale and applies the shared law');
  check(/hud\._rebuild\(\)/.test(bt), 'changing UI scale in the battle menu rebuilds the HUD at once (ui_spec.md 4.4)');
}

// 3. AC5: the battle theme draws a visible focus ring, and the menu and end card take keyboard focus
const hud = read('godot/ui/battle/hud.gd');
check(!/set_stylebox\("focus", "Button", StyleBoxEmpty/.test(hud), 'battle theme focus stylebox is not empty (AC5, ui_spec.md 6.2)');
// #314 check condition 4: the ring has one source, glass_shell.gd focus_ring, installed by make_theme; hud.gd takes the
// theme and does not set a focus stylebox of its own
const gsh = read('godot/ui/theme/glass_shell.gd');
const ringFn = (/static func focus_ring\([^)]*\)[^\n]*\n([\s\S]*?)\n\n/.exec(gsh) || [])[1] || '';
const uif2Theme = read('godot/ui/theme/ui_f2_theme.gd');
const focusOk = (/f\.draw_center = false/.test(ringFn) && /f\.border_color = BONE/.test(ringFn) && /set_border_width_all\(maxi\(2,/.test(ringFn)) ||
  (/_uif2\(\)\.focus_box\(k\)/.test(ringFn) && /"focus_ring\.png"[\s\S]*?"center": false/.test(uif2Theme));
check(focusOk, 'battle theme focus ring is the shared ring: no fill, crisp perimeter (glass_shell.gd focus_ring / ui_f2_theme.gd)');
check(/th\.set_stylebox\("focus", "Button", focus_ring\(k\)\)/.test(gsh) && /GS\.make_theme\(/.test(hud), 'the battle theme takes its focus ring from glass_shell.gd make_theme');
check(!/set_stylebox\("focus"/.test(hud), 'hud.gd sets no focus stylebox of its own (one source for the ring)');
check(/func _button\([^)]*keys := false\)/.test(hud) && /Control\.FOCUS_ALL if keys else Control\.FOCUS_NONE/.test(hud), 'battle buttons take focus only when asked (keys)');
check(/_button\(str\(it\[0\]\), str\(it\[1\]\), it\[2\] if it\.size\(\) > 2 else null, it == items\[0\], true\)/.test(hud), 'battle menu buttons take keyboard focus');
// The Continue caption names its destination. Check focus by action so the copy can vary.
check(/_button\([^,\n]+, "continue", null, true, true\)/.test(hud) && /_button\("Fight again", "restart", null, true, true\)/.test(hud), 'end card buttons take keyboard focus');
const t = read('godot/main/title.gd');
const okit = read('godot/ui/theme/orders_kit.gd');
check(/Kit\.button\(/.test(t) && /add_theme_stylebox_override\("focus", GS\.focus_ring\(k\)\)/.test(okit), 'title buttons use the shared focus ring (through the orders kit, issue 1217)');

// 4. TY6: no port text under the floor (a one-glyph ornament, like the side panel's gilt diamond, is not text)
const gs = diff.godotSizes(files);
const roleSizes = diff.textRoleSizes();
// Issue 4155. Measure the actual type used by the board facts, including the
// compact zoom floor. A chip must disappear whole when no legal seat remains.
{
  const marks = hud.slice(hud.indexOf('func place_wave_tag('), hud.indexOf('func plate_names_under_panels('));
  const plate = read('godot/ui/battle/ship_plate.gd');
  check(marks.includes('s(17)') && marks.includes('s(360)') && marks.includes('s(4)') &&
    marks.includes('append_hulls') && !/_trim\(|create_tween|PanelContainer|Color\("#/.test(marks),
    'wave facts use the kit palette, scaled floor, width and hull clearance without trimming');
  check(plate.includes('maxf(17.0, value * _zoom)') && plate.includes('tags.slice(0, 2)') &&
    plate.includes('176.0 * _k'), 'plate facts respect the zoom floor and measured two-tag budget');
  for (const test of ['ui/battle/test/ledger_readability_test', 'ui/test/ui_craft_4077_check']) {
    check(read('godot/' + test + '.gd').includes('Vector2i(2560, 1440)'), test + ' includes the 1440p viewport');
  }
}
const low = gs.filter(r => r.v < MIN_TEXT && !(r.how !== 'orders kit role' && r.text && /^"[^\w\s]"$/.test(r.text)));
for (const r of low) check(false, `text size ${r.v} under the ${MIN_TEXT} floor at ${r.at} (ui_spec.md 4.3)`);
// #282 (N1): a real assertion that the scan read rows, so a regex that stops matching fails instead of passing silently
// (issue 652: the retired Lime builders left hud.gd; issue 2732 now counts each shared role call as well)
check(gs.length >= 250, `text floor scan read ${gs.length} font size uses (expected at least 250; check godotSizes in ui_constants_diff.js)`);
for (const [role, size] of roleSizes) check(size >= MIN_TEXT, `orders kit role "${role}" size ${size} is under the ${MIN_TEXT} floor`);
check(gs.some(r => r.at.startsWith('godot/ui/')) && gs.some(r => r.at.startsWith('godot/main/')), 'text floor scan covers font sizes in both godot/ui and godot/main');
check(gs.some(r => r.how === 'theme default'), 'text floor scan reads the theme default font size form (default_font_size = s(15), N1)');
{
  const source = [
    'const UI = preload("res://ui/theme/orders_kit.gd")',
    'func _plain(value, screen, role, col, face, style):',
    '  return UI.role_label(value, screen, role, k, col, face, style)',
    'func draw():',
    '  _plain(str(value.get("n", "None")), "Help", "title")',
    '  _plain("Other", "Help", "title")',
    '  UI.role_label("Styled", "Help", "title", k, color, null, "hint")',
    '  UI.set_text_role(button, "Help", "disclosure", k)',
    '  UI.role_preview("Preview", "Help", "hint", k)',
    '  UI.append_text(box, "Full", "Help", "detail", k)',
    '  UI.disclosure(box, "Details", "Help", k)',
    '  UI.role_px("number", k)',
    '  # UI.role_label("Not a use", "Help", "title", k)',
    "  var copy = '_plain(\"Not a use\", \"Help\", \"title\")'",
  ].join('\n');
  const sizes = new Map(roleSizes).set('title', MIN_TEXT - 1);
  const rows = diff.godotRoleSizes('godot/ui/campaign/campaign_ui.gd', source, sizes);
  const expected = [MIN_TEXT - 1, MIN_TEXT - 1, sizes.get('hint'), sizes.get('body'),
    sizes.get('body'), sizes.get('body'), sizes.get('action'), sizes.get('number')];
  check(rows.length === expected.length && rows.every((r, i) => r.v === expected[i] && r.at.endsWith(':' + (i + 5))),
    'role scan reports each real use at its own line, resolves styling and fallback, and catches a below-floor shared cap');
}

// 4b. issue 729: the Career screen's dim labels (BONE3) hold RULEBOOK 9.4's 4.5:1 on their card (IRON). The real labels
// are measured by godot/ui/career/test/career_readability_test.gd; this is the standing source guard, with the same
// luminance and contrast functions as ledger_readability_test.gd.
{
  const cs = read('godot/ui/career/career_screen.gd');
  // CR4 takes the orders-sheet colours from the shared theme. Resolve aliases so
  // the source guard still measures the same live colours as the Godot check.
  // Issue 3894: Career now names the Tier 3 kit's meanings through UiF2 (ui_f2_theme.gd), so UiF2. aliases resolve too.
  const theme = read('godot/ui/theme/glass_shell.gd');
  const f2 = read('godot/ui/theme/ui_f2_theme.gd');
  const hx = (n, source = cs, depth = 0) => {
    if (depth > 4) return '';
    const m = new RegExp('const ' + n + ' := Color\\("#([0-9a-fA-F]{6})"\\)').exec(source);
    if (m) return m[1];
    const alias = new RegExp('const ' + n + ' := (GS\\.|UiF2\\.)?([A-Z_0-9]+)').exec(source);
    return alias ? hx(alias[2], alias[1] === 'GS.' ? theme : alias[1] === 'UiF2.' ? f2 : source, depth + 1) : '';
  };
  const lin = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  const lum = h => { const [r, g, b] = [0, 2, 4].map(i => lin(parseInt(h.slice(i, i + 2), 16) / 255)); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
  const ratio = (a, b) => { const la = lum(a), lb = lum(b); return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05); };
  const dim = hx('BONE3'), card = hx('IRON');
  const c = dim && card ? ratio(dim, card) : 0;
  check(!!dim && !!card && c >= 4.5, `Career dim labels (BONE3 #${dim}) are ${c.toFixed(2)}:1 on the card (IRON #${card}); RULEBOOK 9.4 needs 4.5 (issue 729)`);
}

// 5. HD9: one hull-low line in the port
const shipPlate = read('godot/ui/battle/ship_plate.gd');
const campaignHull = read('godot/ui/campaign/campaign_ui.gd');
const battleLows = [hud, shipPlate].flatMap(source => [...source.matchAll(/HULL_LOW if \w+ < ([\d.]+)/g)]);
const lows = [...battleLows, ...campaignHull.matchAll(/(?:BLOOD|HULL_LOW) if f < ([\d.]+)/g), ...campaignHull.matchAll(/HULL_LOW if float\(s\["frac"\]\) < ([\d.]+)/g)].map(m => +m[1]);
// (issue 652: the Lime roster row left hud.gd; the battle's fleet foot is drawn by ledger.gd with its own hull line)
check(lows.length >= 3 && lows.every(v => v === 0.35), `every hull-low line is 0.35: nameplate, campaign bars and hull figures (HD9; found ${lows.join(', ')})`);

// 7. issue #344 (UI rollout 1): the campaign pages are in Lime Tactical, and the campaign map is the Briefing layout
// (Ryan's pick, FINDINGS R165; docs/archive/briefs/campaign_map_briefing.md). These are code-structure checks: they read
// the source. What the map does when it runs (it only reads; Muse's check of PR 349, condition 1) is tested by behaviour in
// godot/campaign/test/map_readonly_test.gd, which CI runs with the campaign checks (run_campaign_checks.sh, issue 1654).
{
  const cui = read('godot/ui/campaign/campaign_ui.gd'), m3 = read('godot/ui/campaign/map3d.gd'), mi = read('godot/ui/campaign/map_intel.gd');
  const cb = read('godot/ui/campaign/choice_button.gd'), gsh2 = read('godot/ui/theme/glass_shell.gd'), view = read('godot/campaign/campaign_view.gd');
  const msh = read('godot/ui/campaign/map3d_shaders.gd');
  const fleet = read('godot/ui/campaign/fleet_manifest.gd');
  check(/const GS = preload\("res:\/\/ui\/theme\/glass_shell\.gd"\)/.test(cui) && /const BONE := GS\.TEXT\b/.test(cui) && /GS\.MAP_EMBER/.test(cui) && !/GS\.(?:GILT\w*|ON_GILT|KEY_FG)\b/.test(cui), 'campaign_ui.gd takes its palette from the orders sheet (RULEBOOK 9)');
  check(!/Color\("#[0-9a-fA-F]{6}"\)/.test(cui), 'campaign_ui.gd writes no colour hex of its own (new colours go into glass_shell.gd first)');
  check(!/Color\("#[0-9a-fA-F]{6}"\)/.test(mi), 'map_intel.gd writes no colour hex of its own');
  check(/GS\.make_theme\(k, font, font_semi, 17\)/.test(cui) && !/set_stylebox\("focus"/.test(cui), 'campaign theme is GS.make_theme at base 17 and sets no focus stylebox of its own (one ring, ui_spec.md 6)');
  check(!/Barlow|Michroma|Oxanium/.test(cui), 'campaign screens use the glass_shell.gd faces, not the old Barlow, Michroma and Oxanium');
  check(/font = GS\.body\(\)/.test(cui) && /font_goth = GS\.display\(k\)/.test(cui) && /font_caps = GS\.caps\(k\)/.test(cui), 'campaign fonts come from glass_shell.gd and the tracked faces follow k');
  check(!/modulate\.a = 0\.5/.test(cb) && /tagl\("Locked", BONE3\)/.test(cui), 'a disabled choice dims its words and says LOCKED, not a 50% fade (MN12, ui_style.md 3)');
  check(/draw_style_box\(ring/.test(cb) && /b\.ring = GS\.focus_ring\(k\)/.test(cui), 'campaign choices draw the shared focus ring when focused');
  const modal = cui.slice(cui.indexOf('func _modal('), cui.indexOf('func _salvage_choices('));
  const branches = modal.split(/^\t\t(?="|_:)/m);
  const finishes = ['lineagePick', 'lineageRespec', 'intro', 'abandon', 'sell', 'event_result', 'victory', 'retreat'];
  check(finishes.every(name => branches.some(branch => branch.startsWith(`"${name}"`) && /\bfin\(/.test(branch))) &&
    branches.every(branch => (branch.match(/\bfin\(/g) || []).length <= 1) && !/abtn\([^\n]*, true, false, acts\)/.test(cui),
  'dialogs with a finishing action use one shared fin control, and choice dialogs need no extra button (R148)');
  check(/"fleet": body = _fleet/.test(cui) && /Rect2\(sheet_x, height - 80, sheet_w, 56\)/.test(fleet) && /GS\.sheet_jump_boxes/.test(fleet) && /"shipyard": b = fin\("Leave shipyard"/.test(cui), 'FL5 Done and the shipyard finishing action stay fixed bottom right');
  check(/func _well_text\(/.test(cui) && /_well_text\(v\)/.test(cui), 'dialog words are gathered onto wells (every line on a backing, ui_style.md 3)');

  // the Briefing layout: the map screen's own section of campaign_ui.gd
  const sec = (cui.match(/# -+ the sector map: the Briefing layout[\s\S]*?\n(?=# -+ ship cards, fleet, shipyard)/) || [''])[0];
  check(sec.length > 4000, 'campaign_ui.gd has the Briefing layout section (the map screen)');
  const fn = name => { const at = sec.indexOf('func ' + name + '('); return at < 0 ? '' : sec.slice(at).split(/\n(?=func )/)[0]; };
  const orders = sec.slice(sec.indexOf('func _sheet_words'), sec.indexOf('func _open_overlay'));
  const status = read('godot/ui/campaign/map_status_bar.gd');
  // Issue 3809 (Ryan's D2 pick, Dec 7): the header stays unboxed on a scrim; the fleet and route blocks take the Tier 3 kit frame.
  check(/const COL_W := 540\.0/.test(sec) && /const COL_PAD := 40\.0/.test(sec) && /MarginContainer.new/.test(fn('_briefing_column')) && /Frames\.SCRIM/.test(fn('_briefing_column')) &&
    /"SectorHeader"/.test(fn('_briefing_column')) && /MapStatusBar\.build\(/.test(fn('_briefing_column')) &&
    /"FleetBlock"[\s\S]*Frames\.panel\(k/.test(fn('_briefing_column')) && /"RouteBlock"[\s\S]*Frames\.panel\(k/.test(fn('_briefing_column')) && !/GS\.column/.test(fn('_briefing_column')), 'D2 column: 40 px margins, unboxed sector header on a scrim, kit frames on the fleet and route blocks');
  check(/sheet_veil\.anchor_right = 0\.43/.test(m3) && /GS\.sheet_veil/.test(m3) && /0\.96/.test(gsh2), 'a smooth dark veil reaches 43 percent of the map, below its words');
  check(/#ff8a3a/.test(gsh2) && /#f0eade/.test(gsh2) && /#c4beb0/.test(gsh2) && /#969084/.test(gsh2) && /#ff559e/.test(gsh2), 'orders sheet palette matches the approved ember, text and Nemesis colors');
  check(!/\bGILT\b|\bGILT2\b|GS\.jump_boxes|GS\.keycap_flat|GS\.thin_bar/.test(orders + m3), 'no lime, key badges or hull bars on the orders sheet or map');
  // Issue 3809 (Neon r1, Board approved Dec 14): the map's go action is the Tier 3 kit's filled ember button (R585).
  check(/Frames\.T3\.go\(b, k/.test(fn('_jump_button')) && /px\(56\)/.test(fn('_jump_button')) && /focus/.test(fn('_jump_button')) && !/sheet_jump_boxes/.test(fn('_jump_button')), 'the jump action is the kit go button (filled ember, 56 px, its own focus ring)');
  const jumpStyle = gsh2.slice(gsh2.indexOf('static func sheet_jump_boxes'), gsh2.indexOf('# ---------------------------------------------------------------- type', gsh2.indexOf('static func sheet_jump_boxes')));
  const jumpStyleOk = (/set_border_width_all\(maxi\(2/.test(jumpStyle) && !/corner_radius|shadow/.test(jumpStyle)) ||
    /_uif2\(\)\.button_boxes\("cta", k\)/.test(jumpStyle);
  check(jumpStyleOk, 'the shared CTA chrome (sheet_jump_boxes: fleet Done, HUD) stays non-rounded');
  for (const [file, family] of [['BigShouldersDisplay-VF.ttf','Big Shoulders'], ['Barlow-Regular.ttf','Barlow'], ['Barlow-Medium.ttf','Barlow'], ['AzeretMono-VF.ttf','Azeret Mono']]) {
    check(fs.existsSync(path.join(ROOT,'godot/ui/theme/fonts',file)) && fs.statSync(path.join(ROOT,'godot/ui/theme/fonts',file)).size > 50000, family + ' font exists: ' + file);
  }
  check(/sheet_body\(\)/.test(fn('_sheet_words')) && /maxf\(17, size\)/.test(fn('_sheet_words')) && /sheet_medium\(\)/.test(fn('_sheet_words')), 'sentences use Barlow at a minimum of 17 px');
  check(/sheet_name\(\)/.test(fn('_sheet_name')) && /fs > 28/.test(fn('_sheet_name')) && /to_upper/.test(fn('_sheet_name')) && !/OVERRUN_TRIM|clip_text/.test(fn('_sheet_name')), 'names use Big Shoulders in capitals, wrap without trimming, and stay at least 28 px');
  const mapFile = 'godot/ui/campaign/campaign_ui.gd';
  const roleSize = (fnName, value) => diff.godotRoleSizes(mapFile, fn(fnName), roleSizes)
    .find(row => row.sizeRole !== undefined && row.text && value.test(row.text))?.v;
  const regionSize = roleSize('_briefing_column', /^H\["region"\]/);
  const routeSize = roleSize('_route_row', /^str\(r\["name"\]\)\.to_upper\(\)$/);
  const jumpSize = roleSize('_jump_button', /^text$/);
  // Plain A R2 keeps both route names at one size. The region leads, then the fixed jump action, then the rows.
  check(regionSize > jumpSize && jumpSize > routeSize && /var title = _plain\(str\(r\["name"\]\)\.to_upper\(\)/.test(fn('_route_row')) &&
    (fn('_route_row').match(/_plain\(str\(r\["name"\]\)/g) || []).length === 1, 'the region, jump, selected route and other routes use the approved size hierarchy');
  check(/font_num, 17/.test(fn('_fleet_line')) && /Kit\.silhouette\(str\(s\.get\("hull_code"/.test(fn('_fleet_line')) && /Frames\.hull_bar/.test(fn('_fleet_line')) && /OVERRUN_TRIM_ELLIPSIS/.test(fn('_fleet_line')) && !/thin_bar/.test(fn('_fleet_line')), 'D2 fleet rows: silhouette, name, thin hull bar and Azeret hull figures in separate space (full name on hover)');
  check(/mini\(7, fleet.size\(\)\)/.test(orders) && /FleetScroll/.test(orders) && /OrdersScroll/.test(orders), 'large fleets and extreme route cases scroll without shrinking text');
  check(/for r in _routes: routes_v\.add_child\(_route_row\(r\)\)/.test(fn('_briefing_column')) &&
    /tbtn\("Route details", [^\n]*_open_overlay\.bind\("route"\)/.test(fn('_briefing_column')) &&
    /rv\.add_child\(sc\)[^\n]*rv\.add_child\(_jump_button\(\)\)/.test(fn('_briefing_column')) &&
    !/_jump_button|\["then"\]/.test(fn('_route_row')), 'routes stay in number order, Route details heads the route block, and Jump stays below the list');
  check(/FleetManifest\.new/.test(cui) && /View\.faction_action\(C\)/.test(fleet) && /C\.act\("factionVerb"/.test(fleet) && !/_action_line|faction_action/.test(fn('_briefing_column')), 'the unchanged faction purchase action lives in FL5 Fleet and refits');
  check(/GS\.sheet_pips/.test(fn('_route_row')) && /GS\.pips\(k, f\.hunter\.clock, GS\.HUNTER/.test(status) && !/persona_d|\.clock|\["clock"\]|\.\w*pips\(/.test(fn('_hunter_block')), 'danger and hunt use square pips; the trait sentence stays in the Dossier');
  check(/View\.routes\(C\)/.test(sec) && /View\.hunter\(C\)/.test(sec) && /View\.hunter_dossier\(C\)/.test(sec) && /View\.sector_notes\(C\)/.test(sec) && /View\.fleet_rows\(C\)/.test(sec) && /View\.purse\(C\)/.test(status), 'the map screen reads routes, the Nemesis, the sector, the fleet and the purse through the view');
  check(!/\bR\[|C\.RUN\[|C\.RUN\.get\(|\bR\.get\(/.test(sec + status), 'the map screen reads no save field by name (everything comes through campaign_view.gd)');
  check(/func _dossier\(/.test(sec) && /func _map_key\(/.test(sec) && /func _slide_over\(/.test(sec), 'the Dossier and the Map key are the two slide-overs');
  check(/"Map detail: "/.test(sec) && /"Tips: "/.test(sec) && /Rival raiders/.test(sec) && /in range\[\/b\]/.test(sec), 'Map detail, Tips, rival raiders and cores in range live in the Map key');
  check(/func pick_route\(/.test(sec) && /KEY_KP_1/.test(cui) && /pick_route\(str\(_routes\[rn\]\["id"\]\)\)/.test(cui), 'a route is picked by its row, its number key or its stop on the map');

  // the map itself
  const system = read('godot/ui/campaign/map3d_system.gd');
  for (const key of ['boneyard', 'nebula', 'world', 'frontier', 'deep']) {
    check(system.includes('"' + key + '":') && gsh2.includes('"' + key + '"'), 'R174: ' + key + ' has region scenery and a shared emblem');
  }
  check(/GS\.region_emblem/.test(fn('_briefing_column')) && /GS\.region_emblem/.test(fn('_map_key')) && /2\.0 \* k/.test(gsh2), 'region emblems use the shared line artwork on the rail and Map key');
  check(/Battles take place among/.test(fn('_map_key')) && /C\.REGIONS\[region\]\["route"\]/.test(fn('_map_key')), 'the region battle-setting line comes from the live region routes');
  check(/Flown routes are hidden/.test(fn('_map_key')) && !/Flown routes are fainter/.test(fn('_map_key')), 'the Map key states that flown routes are hidden');
  check(/System\.fight_group\(/.test(m3) && /_map_ship_rim\(ship\)/.test(m3), 'fight models use the seeded group plan and every member gets a faint rim; live sizes and counts are checked by map_readonly and map_travel');
  check(/mini\(3, fleet\.size\(\)\)/.test(orders) && /px\(ROUTE_RH\)/.test(fn('_route_row')) && !/row_height/.test(fn('_route_row')), 'D2: every route row keeps one height, four-route forks scroll the routes, and the fleet keeps three lines');
  check(!/_add_orbits|sys\.orbit\(|sys\.orbit_arc\(/.test(m3) && !/STAR_ARCS/.test(system + msh), 'R174: no orbit guides or background star arcs are built around the sun');
  check(/const STOP_ICON_PX := 24\.0/.test(gsh2) && /GS\.stop_icon\(/.test(m3) && /GS\.stop_key\(/.test(sec), 'R174: map and Map key share the 24 px icon and its scaled halo');
  check(/func _enemy_fleet\(/.test(m3) && /if fight:\s+top = _enemy_fleet/.test(m3) && !/_place_scene/.test(m3), 'R174: every fight uses an enemy fleet, without battlefield scenery');
  check(/L\["mi"\]\.visible = not behind/.test(m3), 'R174: routes behind the fleet are hidden');
  check(/const BACKDROP_K := 0\.7/.test(m3) && /"backdrop_k": BACKDROP_K/.test(m3) && !/background_energy_multiplier/.test(m3) && /sys\.backdrop_k = BACKDROP_K/.test(m3), 'issue 4030: the map backdrop (sky, near stars, embers) is lifted to 0.7 strength for readability');
  check(/const TIER_LIGHT := \[1\.0, 0\.92, 0\.70\]/.test(m3) && /const TIER_SCALE := \[1\.0, 0\.85, 0\.425\]/.test(m3) && /func _set_tier\(/.test(m3), 'issue 4030 R3 (updating R170): stops ahead keep 85% size and 92% brightness; cut-off stops keep 70% brightness so lit miniatures remain readable');
  check(!/sys\.halo\(|sys\.threat\(|"RING"|_strip_text|func _chip\(|GS\.strip\(|GS\.tag\(/.test(m3), 'no rings, halos, threat holograms, strips or tags on the map');
  check(/"LANE_FLAT"/.test(m3) && !/sys\.mat\("LANE",/.test(m3) && /const LANE_FLAT := /.test(msh) && !/hazard|flow|halo/.test((msh.match(/const LANE_FLAT := """[\s\S]*?"""/) || [''])[0]), 'routes are flat lines: no flow, hazard chevrons or halo');
  check(/for_screen\(Color\(GS\.MAP_EMBER, 1\.0\)\); w = LANE_NEXT/.test(m3) && /pale\(LANE_AHEAD\); var w = LANE_W/.test(m3) && /pale\(GS\.PALE_CUT\)/.test(m3) && !/0\.53, 0\.74, 1\.0/.test(m3), 'routes to the next jumps are ember and wider; every other route is one thin pale line, cut-off ones fainter; no blue routes');
  check(/const LANE_AHEAD := 0\.45\b/.test(m3) && /const LANE_LIT := 0\.62\b/.test(m3) && /const LANE_W := 0\.9\b/.test(m3) && /const LANE_NEXT := 1\.55\b/.test(m3) && /const LANE_HOT := 2\.1\b/.test(m3) && /const MINI_MASK := 1 \| LAYER_AHEAD \| LAYER_BEHIND/.test(m3) && /_mini_key\.light_cull_mask = MINI_MASK/.test(m3) && /_rim\.light_cull_mask = MINI_MASK/.test(m3) && /_fill\.light_cull_mask = MINI_MASK/.test(m3), 'issue 4030 R3: lit miniatures, not node pads: the key, rim and sector fill reach only the stops and the fleet, and the lanes read crisp (0.45 ahead, 0.62 lit, 0.9 px, ember 1.55 px, pointed-at 2.1 px)');
  { const num = n => +((m3.match(new RegExp('const ' + n + ' := ([0-9.]+)')) || [])[1]); check(num('LANE_AHEAD') < num('LANE_LIT') && num('LANE_LIT') < num('LANE_LOOK') && num('LANE_W') < num('LANE_NEXT') && num('LANE_NEXT') < num('LANE_HOT'), 'issue 4012/4030: lane order holds: ahead < lit < a pointed-at jump\'s ways on, and plain < ember < pointed-at width'); }
  check(/GS\.halo_text\(overlay/.test(m3) && /(GS|Frames)\.marker\(overlay/.test(m3) && /GS\.diamond\(overlay/.test(m3), 'map words are plain text with a dark halo, next jumps carry the square number marker, Nemesis stops the red diamond');
  const mapSizes = [...m3.matchAll(/int\((\d+(?:\.\d+)?) \* s\)/g)].map(m => +m[1]);
  check(mapSizes.length >= 5 && mapSizes.every(v => v >= MIN_TEXT), `map words are at or above the text floor (found ${mapSizes.join(', ')})`);
  check(/GS\.tip\(ui\.k\)/.test(m3) && /func _fill_card\(/.test(m3), 'the hover tip is the one box on the map (glass_shell.gd tip)');
  // Muse's check of PR 349, condition 2: the three unbacked detail lines. Two are gone from the map; IN FLIGHT carries the halo.
  check(!/func _text\(/.test(m3) && /GS\.halo_text\(overlay, f14, Vector2\(fr\.get_center\(\)\.x - w3 \* 0\.5/.test(m3), 'the board shape and reward detail lines are gone from the map; the in-flight line carries the halo');
  // Muse's check of PR 349, condition 3: the names this build retires are gone from the theme; the kept ones are in ui_style.md 5
  const style = read('contrib/opus/briefs/ui_style.md');
  check(!/\bDANGER_|const DANGER\b|const STOP\b|ROUTE_SAFE|ROUTE_RICH/.test(gsh2) && !/GS\.(DANGER|STOP|ROUTE)\b/.test(cui + m3 + mi), 'the danger band, stop glyph and route planner colours are retired from glass_shell.gd');
  for (const name of ['BLUE', 'SHADE', 'COLUMN', 'HAIR', 'ROW_LIT', 'ROW_HOVER', 'HALO', 'PALE']) check(new RegExp('const ' + name + ' := ').test(gsh2) && new RegExp('\\| [^|\\n]*\\b' + name + '\\b[^|\\n]* \\|').test(style), `${name} is in glass_shell.gd and has its row in ui_style.md section 5`);
  check(/campaign map exception/i.test(style), 'ui_style.md records the campaign map exception to section 3 (plain words with a dark halo)');

  // the view: the functions the screens read through, and the spelling half of the read-only rule (the behaviour half is
  // godot/campaign/test/map_readonly_test.gd)
  for (const fn of ['header', 'purse', 'admiral', 'fleet_rows', 'hold_count', 'aspect', 'routes', 'stop', 'hunter', 'hunter_dossier', 'sector_notes', 'faction_action', 'run_notes']) check(new RegExp('static func ' + fn + '\\(C').test(view), `campaign_view.gd offers ${fn}() (audit pass 1, finding 12)`);
  const code = t => t.replace(/#.*$/gm, '');
  check(!/\bRUN\[[^\]]*\]\s*=|\.RUN\[[^\]]*\]\s*=/.test(view) && !/C\.act\(/.test(view), 'spelling check: campaign_view.gd assigns to no run field and calls no action');
  // a call that resolves the commander: hunterActive, ensureHunter, and the rules that fall back to hunterActive when they are
  // given no commander (hunterNodeIs(n), hunterBeh(), hunterPanelData(), hunterFull(), hunterMeetingLine()). R589 renamed them from nem.
  const resolvers = /C\.(hunterActive|ensureHunter|hunterNodeTag|hunterBattleCfg|hunterReveal|hunterClockAdd|hunterStrike)\(|C\.(hunterBeh|hunterPanelData|hunterFull|hunterMeetingLine)\(\)|C\.hunterNodeIs\([^,()]*\)/;
  check(!resolvers.test(code(view)) && /C\.hunterNodeIs\(n, N\)/.test(view) && /C\.hunterPanelData\(N\)/.test(view) && /C\.hunterWarnLine\(N\)/.test(view), 'spelling check: campaign_view.gd hands the commander it read (C.hunterRead) to the campaign rules and calls none that resolves or creates one');
  check(!resolvers.test(code(m3)) && !resolvers.test(code(mi)) && !resolvers.test(code(sec + status)) && /View\.hunter_read\(C\)/.test(cui), 'spelling check: the map, its estimate and the map screen call none of them either');
  const cgd = read('godot/campaign/campaign.gd');
  check(/func hunterBeh\(N0 = null\)/.test(cgd) && /func hunterNodeIs\(n, N0 = null\)/.test(cgd) && /func hunterPanelData\(N0 = null\)/.test(cgd) && /var st = hunterBeh\(N\)\.get\("strike"\)/.test(cgd), 'campaign.gd lets a reader pass the commander it already read (hunterBeh, hunterNodeIs, hunterPanelData, hunterWarnLine)');
  check(/map_readonly_test\.gd/.test(read('godot/campaign/test/run_campaign_checks.sh')) && fs.existsSync(path.join(ROOT, 'godot/campaign/test/map_readonly_test.gd')), 'the behaviour check of the read-only rule (map_readonly_test.gd) runs with the Nemesis scenarios in CI');
  // report first (Board verdict on finding 12): direct save reads left in the campaign UI, counted, not failed
  const direct = ['godot/ui/campaign/campaign_ui.gd', 'godot/ui/campaign/map3d.gd'].map(f => (read(f).match(/\bR\[|\bC\.RUN\[|C\.RUN\.get\(|\bR\.get\(/g) || []).length);
  console.log(`NOTE direct save reads left in campaign_ui.gd ${direct[0]}, map3d.gd ${direct[1]} (finding 12 report; they move with their screen groups)`);
}

// 8. issue 387 (UI-5): the battle screen clears its armed wing on every cancel path. The behaviour check is
// godot/scenes/battle/test/wing_cancel_test.gd, run by godot/tools/ci/run_checks.sh on GitHub. These are the structure
// guards, so the clearing cannot be dropped silently from the Node-only standing checks.
{
  const bg = read('godot/scenes/battle/battle.gd');
  const body = name => (new RegExp('func ' + name + '\\([^)]*\\)[^\\n]*\\n([\\s\\S]*?)\\n\\n\\n').exec(bg) || [])[1] || '';
  check(/wing_sel = ""/.test(body('select')), 'battle select() clears the armed wing (UI-5, issue 387)');
  check(/wing_sel = ""/.test(body('_cancel')), 'battle _cancel() clears the armed wing (UI-5, issue 387)');
  check(/elif wing_sel != "":[\s\S]*?wing_sel = ""/.test((bg.match(/KEY_ESCAPE:[\s\S]*?KEY_TAB:/) || [''])[0]), 'battle Escape clears the armed wing (UI-5, issue 387)');
  check(fs.existsSync(path.join(ROOT, 'godot/scenes/battle/test/wing_cancel_test.gd')) && /headless\|scenes\/battle\/test\/wing_cancel_test\.gd\|/.test(read('godot/tools/ci/godot_checks.txt')), 'the headless UI-5 behaviour check is listed in godot/tools/ci/godot_checks.txt');
}

// 9. KEEL keeps the orders-sheet brand and measures the layout in the Godot readability check below.
// Structure guards for the Node-only standing checks; the readability numbers (17 px, 28 px Big Shoulders, three strengths,
// 4.5 to 1 over the brightest and darkest board, no overlaps, every function reachable) are measured by the headless
// Godot check godot/ui/battle/test/ledger_readability_test.gd on GitHub.
{
  const led = read('godot/ui/battle/ledger.gd'), bg = read('godot/scenes/battle/battle.gd');
  const gsh3 = read('godot/ui/theme/glass_shell.gd'), board = read('godot/render/board.gd'), sv = read('godot/render/ship_view.gd');
  check(/const Ledger := preload\("res:\/\/ui\/battle\/ledger\.gd"\)/.test(hud) && /func _build_ledger\(/.test(hud) && /ledger\.ship = info/.test(hud) && /ledger\.target = info/.test(hud) && /ledger\.card = info/.test(hud), 'the battle HUD hands every setter to the orders sheet (ledger.gd)');
  // issue 578: the hidden Lime shell is gone; no file under godot/ui/battle/ writes the lime hex
  const battleUi = [];
  (function walk(d) {
    for (const e of fs.readdirSync(path.join(ROOT, d), { withFileTypes: true })) {
      const rel = d + '/' + e.name;
      if (e.isDirectory()) { if (e.name !== 'fonts') walk(rel); }
      else if (/\.(gd|tscn|tres|json)$/.test(e.name)) battleUi.push(rel);
    }
  })('godot/ui/battle');
  for (const f of battleUi) check(!/#c8f53a/i.test(read(f)), `${f} writes no lime hex (the hidden shell is gone, issue 578)`);
  check(/const EMBER := GS\.MAP_EMBER/.test(led) && /const GLACIER := GS\.GLACIER/.test(led) && /const GLACIER := Color\("#92b8e8"\)/.test(gsh3), 'the sheet takes ember and Glacier (#92b8e8) from glass_shell.gd');
  // Issue 3370 run 5: the ST-3 command art Ryan picked (Dec 13) bakes its own 2 px drop into the authored 9-patch, and the
  // sheet names it (SHADOW) to centre words on the face. What stays banned is a code-drawn shadow or rounded StyleBox.
  check(!/GILT|GS\.SHIELD\b|#c8f53a|#4fc4ff|corner_radius|shadow_(?:size|color|offset)|set_shadow/.test(led), 'no lime, no old shield cyan, no rounded corners and no code-drawn shadows on the sheet');
  const shieldReadouts = ['_integrity_header', '_integrity', '_fleet_bars'].map(name => (led.match(new RegExp(`func ${name}\\([\\s\\S]*?\\n(?=func )`)) || [''])[0]);
  const glacierUses = led.split('\n').filter(l => /GLACIER/.test(l) && !/^\s*#|^const /.test(l));
  check(glacierUses.length >= 2 && glacierUses.every(l => shieldReadouts.some(s => s.includes(l))), 'Glacier is used only for shields, including the ship header, bar and fleet bars');
  const brand = read('godot/ui/battle/brand.gd');
  check(/Brand\.keel_faces\(\)/.test(led) && /GS\.sheet_name\(\).*GS\.sheet_body\(\).*GS\.sheet_medium\(\).*GS\.num\(\)/.test(brand), 'H8 battle HUD uses the brand faces (Big Shoulders, Barlow, Azeret Mono)');
  // Issue 3370 run 5: the deck draws the Tier 3 kit's ST-3 art; the ember action is the kit's baked t3_cmd_ember piece.
  const t3kit = read('godot/ui/theme/t3_kit.gd');
  check(/func _action_box\(/.test(led) && /"ember"/.test(led) && /T3\.cmd_box\("ember"/.test(led) && /"t3_cmd_ember_normal"/.test(t3kit)
    && fs.existsSync(path.join(ROOT, 'godot/ui/theme/t3/t3_cmd_ember_normal.png')), 'the one saturated ember action button uses authored machined bevel art (R570)');
  // Issue 4830: the locked BDB-2 deck is the battle's deck, in its locked sizes. Its four parts sit in files of their own.
  const bar = read('godot/ui/battle/deck_bar.gd'), orders = read('godot/ui/battle/deck_orders.gd');
  check(/var range_deck := true/.test(led) && /if range_deck:\r?\n\t\tDeckBar\.lay\(self/.test(led), 'the BDB-2 deck is on (issue 4830)');
  check(/ACTIONS := 486\.0 \+ GAP \+ 234\.0 \+ GAP \+ 206\.0/.test(bar) && /const GAP := 18\.0/.test(bar) && /const WIDTH := 234\.0/.test(orders) && /const RAIL := 206\.0/.test(orders)
    && ['DeckFleet', 'DeckGuns', 'DeckOrders'].every(part => new RegExp(`${part}\\.build\\(ledger`).test(bar)), 'the fleet strip, the 486 px range ruler, the 234 px orders and the 206 px right rail keep the BDB-2 sizes');
  check(/var deck_collapsed := false/.test(led) && /"deck_collapse"/.test(led) && /"deck_collapse":/.test(bg) && /"battle_deck_collapsed"/.test(read('godot/main/main.gd')), 'the old deck and its saved size stay in the code until Ryan has played BDB-2 (issues 3370 and 4830)');
  check(/func _paint_veil\(/.test(led) && /func dark_at\(/.test(led) && /KEEL_VEIL := 0\.94/.test(brand), 'the deck and log report their darkening for readability contrast checks');
  check(fs.existsSync(path.join(ROOT, 'godot/ui/battle/target_card.gd')) && /headless\|ui\/battle\/test\/h5_h6b_hud_check\.gd\|/.test(read('godot/tools/ci/godot_checks.txt')), 'H6-B target card and its headless check exist and are registered (R570, issue 3350)');
  // issue 1374 (R362): board colours come from the one line style's role table (godot/render/line_style.gd)
  const lineStyle = read('godot/render/line_style.gd');
  check(/HOVER_RING: Color = LS\.ROLE\["hover"\]/.test(board) && /"hover": Color\(1\.0, 0\.541, 0\.227/.test(lineStyle) && !/0\.78, 0\.96, 0\.23/.test(board + sv + bg + lineStyle), 'the hovered hex and the ring under the ship that is up are ember on the 3D board (lime retired, R191)');
  check(!/#c8f53a|#4fc4ff/.test(bg), 'battle.gd writes no lime and no old shield cyan');
  // issue 4093: the target card's words are worked out in the pure HUD read model, not battle.gd
  const hudModel = read('godot/ui/battle/hud_model.gd');
  check(/"say": say/.test(bg) && /"hunter": bool\(tu\.get\("hunter", false\)\)/.test(hudModel), 'the activation card carries one short sentence and the target says when it is the Nemesis');
  check(/\["Top-down view: %s" % \(/.test(bg) && /\["Controls", "keys"\]/.test(bg) && /"grid":/.test(bg), 'view keys live under Menu and Controls');
  check(/func show_ask\(/.test(hud) && /ledger\.ask = a/.test(hud) && /func _prompt\(/.test(led), 'the issue 529 tree prompt is docked to the turn block');
  check(/headless\|ui\/battle\/test\/ledger_readability_test\.gd\|/.test(read('godot/tools/ci/godot_checks.txt')), 'the readability check is listed in godot/tools/ci/godot_checks.txt');
}

// 6. the constants script still reads every named Godot item (a pattern that stopped matching is reported, not failed)
const r = diff.build();
const stale = r.pairs.filter(p => /NOT FOUND/.test(p.port.v));
if (stale.length) console.log('NOTE ui_constants_diff items no longer found: ' + stale.map(p => p.id + ' ' + p.what).join('; ') + ' (update PAIRS in ui_constants_diff.js)');
check(typeof r.text === 'string' && r.text.length > 1000, 'ui_constants_diff builds its table');

console.log(`ui_spec_tests: ${pass + fail} checks, ${pass} pass, ${fail} fail`);
process.exitCode = fail ? 1 : 0;
