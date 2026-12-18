extends RefCounted
# The faction crest texture for the campaign screens (campaign_ui.gd's Hunter block). faction_texture(id) returns the
# shared faction logo: Portraits.faction_crest(id), else res://portraits/crests/faction_<stem>.svg, else null (the caller
# then falls back to the faction's first admiral crest). Those six SVGs are Ryan's locked set (Dec 14 2026, issue 3939),
# the same art the Admiral Desk tabs, load screen, shipyard and career screen show:
#   voidsworn  Sunward Crusade: a nine-ray half sun over a three-link chain snapped through the middle link (Vex patch)
#   hegemony   Meridian Directorate: a downward wedge inside a ring of five nodes (Kassar collar pin)
#   ithar      the Glasswrights: a cracked almond lens, one beam in from the left fanning into five rays (Aelith pin)
#   corsair    Ashfall Hullbreakers: a broken salvage plate ring with bracket tabs and shards, three claw slashes
#   chorus     the Chorus: three bio-tendrils spiralling round a spore core inside double resonant wave arcs
#   deathless  Eclipse: a black hollow sun ringed in silver, a lensing halo and a gold star-siphon spike
# Issue 3977: the old Control (make() and its vector-shape _draw fallback, lore round 8 art) had no caller and is gone;
# the career screen draws its own crests (ui/career/crest.gd). R590: the files keep the faction's old id (its stem, listed
# above); callers pass the game id (sunward, meridian, glasswrights, hullbreakers, chorus, eclipse) or the stem.
const FactionIds = preload("res://rules/faction_ids.gd")

static func faction_texture(f: String) -> Texture2D:
	if ResourceLoader.exists("res://portraits/portraits.gd"):
		var Pt = load("res://portraits/portraits.gd")
		if Pt.has_method("faction_crest"):
			var t = Pt.faction_crest(f)
			if t is Texture2D: return t
	var p = "res://portraits/crests/faction_%s.svg" % FactionIds.stem(f)
	if ResourceLoader.exists(p):
		var r = load(p)
		if r is Texture2D: return r
	return null
