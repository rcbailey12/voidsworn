# Issue 4093 (Tech Debt Wave 3A): the small pure words the battle scene and the campaign both print, so battle.gd no
# longer preloads the whole campaign (campaign.gd) for two string helpers. Campaign keeps one-line forwards with the same
# names, so every older caller still works. Words only: nothing here reaches a rules result.
extends RefCounted


# a hull figure as a whole number, rounded up so a live ship never reads 0 (issue 932)
static func hull_text(n) -> String:
	var f = float(n)
	if f <= 0.0: return "0"
	return str(int(ceil(f)))


# a ship's name with "the" before it ("The" to start a sentence); Directorate and Hegemony hull prefixes take none, and a
# name that already starts with "the" keeps one
static func ship_with_article(ship_name: String, sentence_start := false) -> String:
	if ship_name.begins_with("MDV ") or ship_name.begins_with("HNS "): return ship_name
	if ship_name.to_lower().begins_with("the "): return ("The " if sentence_start else "the ") + ship_name.substr(4)
	return ("The " if sentence_start else "the ") + ship_name
