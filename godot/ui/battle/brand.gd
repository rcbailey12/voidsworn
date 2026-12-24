extends RefCounted
# The game's name, its title-screen line and its type faces, in one place for every G2 screen (title, settings, battle
# HUD, campaign fallback). One font set (R436, issue 1406): Michroma is the title wordmark only; headers and small caps
# labels use Big Shoulders Display, body text Barlow and figures Azeret Mono, the same faces as the orders kit
# (godot/ui/theme/fonts, OFL). Every face is loaded, weighted and cached by glass_shell.gd; this file only names them.
#
# Renaming the game: change TITLE (and TAGLINE) here only. Both follow contrib/opus/compute/rename_map_final.md. The title screen fits any
# length on one line; the window title follows TITLE.

const TITLE := "Embers of the Hollow Sun"   # lore round 8, approved by Ryan Oct 27 (FINDINGS R59)
const TAGLINE := "Four thousand years after a dead star left six ancient cores adrift, six fleets race to the Hollow Sun. Every ship and captain you lose stays lost."

const GS := preload("res://ui/theme/glass_shell.gd")
const WORDMARK_PATH := GS.WORDMARK_PATH   # R436 C28: Michroma is the wordmark only
const BODY_DIR := GS.FONT_DIR

# KEEL uses the same orders-sheet colours and faces as the other game screens.
const KEEL_VEIL := 0.94
const KEEL_LOG_VEIL := 0.74   # issue 4302: dark enough that a bright planet never washes a log line out
const KEEL_TEXT_EDGE := Color("#08090b")


static func keel_faces() -> Array[Font]:
	return [GS.sheet_name(), GS.sheet_body(), GS.sheet_medium(), GS.num()]


# Issue 1204: the faces live in glass_shell.gd, so dropping them here drops them there (render/static_caches.gd, at quit)
static func clear_static() -> void:
	GS.clear_static()


static func load_font(p: String) -> Font:
	return GS.load_font(p)


# the game's name on the title screen, and nothing else (R436 C28): Michroma
static func wordmark() -> Font:
	return GS.wordmark()


# headers: "Round 1", banners, end card, menu and panel titles (R436 C28): Big Shoulders Display, the orders sheet's head face
static func display() -> Font:
	return GS.sheet_name()


# small caps labels (section heads): Big Shoulders Display, letter-spaced; pass the text upper-cased
static func caps() -> Font:
	return GS.caps_spaced(1)


static func body() -> Font:
	return GS.body()


static func body_semi() -> Font:
	return GS.semi()


# the largest size up to max_size at which text fits in width pixels on one line
static func fit_size(text: String, f: Font, max_size: int, width: float) -> int:
	var sz := max_size
	while sz > 17 and f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x > width:
		sz -= 2
	return sz
