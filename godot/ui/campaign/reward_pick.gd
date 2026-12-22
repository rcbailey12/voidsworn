extends Node
signal picked(key: String)
## Issue 4299 (A5): one way to choose in every campaign dialog. A click, Tab or a digit selects an option and lights it;
## Enter or the one ember button in the footer confirms it. Nothing is ever taken by the digit press itself. The dialog
## opens with nothing selected (unless there is only one thing to take), so an Enter carried over from the last dialog
## can never spend a permanent choice.
##
## Each option is a choice_button.gd card, which keeps its own action: confirming fires the card, so its cue and the
## player-path recorder (campaign_ui.press_tag) work as they did.

const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")

# What the footer button reads before and after a pick, by action. %s is the option's own name.
const WORDS := {
	"takeBoon": ["Choose a Protocol", "Take %s"],
	"takePerk": ["Choose a Perk", "Take %s"],
	"takeRelic": ["Choose Salvage", "Take %s"],
	"eatCore": ["Choose a Core", "%s"],
	"eventChoice": ["Choose an Option", "Confirm: %s"],
	"repairStop": ["Choose a Repair", "Confirm: %s"],
	"rewardNext": ["Choose a Payoff", "Take %s"],
	"offerLineage": ["Choose a Skill", "Record %s"],   # the Lineage page's own footer (campaign_ui.gd _lineage_page)
}
const NAME_LIMIT := 34   # a longer option name would stretch the footer past the dialog, so the button says Confirm

var options: Array = []   # the cards, in digit order
var names: PackedStringArray = []
var at := -1
var commit: Button = null
var _k := 1.0
var _act := ""
var _shown := ""
var _chimed := false   # a reward chimes once: when it is first picked, or when it is taken if there was nothing to pick


# Cards (in digit order) and the names the button prints. keep is the action and argument picked before a rebuild.
func setup(cards: Array, card_names: Array, act: String, k: float, keep := "") -> void:
	name = "RewardPick"
	options = cards
	names = PackedStringArray(card_names)
	_act = act
	_k = k
	commit = Button.new()
	commit.name = "PickCommit"
	commit.focus_mode = Control.FOCUS_ALL
	commit.set_meta("kit_silent", true)   # the card it fires plays the reward's own cue
	commit.set_meta("commit", true)
	commit.pressed.connect(confirm)
	for i in options.size():
		var card: Control = options[i]
		card.selecting = true
		card.on_confirm = confirm   # Enter or Space on the lit card is the footer button: one latch, never a second chime
		card.chosen.connect(select.bind(i))
		if keep != "" and key_of(card) == keep:
			at = i
			_chimed = true
	if at < 0 and options.size() == 1: at = 0
	_show()


## A focused button takes Enter itself, when the key comes up. A dialog's own Enter leaves it alone, unless the button is
## the dialog's commit: else Enter on Reroll, Back or a ship's card would also take the reward behind it.
static func enter_is_spoken_for(view: Viewport) -> bool:
	var owner := view.gui_get_focus_owner()
	return owner is BaseButton and not owner.disabled and not owner.get_meta("commit", false) and not owner.get_meta("finish", false)


static func key_of(card: Control) -> String:
	return "%s|%s" % [card.get_meta("press_act", ""), card.get_meta("press_arg", "")]


func picked_key() -> String:
	return key_of(options[at]) if at >= 0 and at < options.size() and is_instance_valid(options[at]) else ""


func select(i: int) -> void:
	if i < 0 or i >= options.size() or i == at: return
	at = i
	# The first pick sounds like the reward it lands on; a change of mind only clicks.
	Kit.play("ui_click" if _chimed else Kit.press_cue(str(options[i].get_meta("kit_sound", "quiet"))))
	_chimed = true
	_show()
	picked.emit(picked_key())


# A digit moves the highlight and always brings the keyboard with it, even from Reroll or Back: the next Enter must take
# what the digit just lit, never the button that had the focus before it.
func select_by_key(i: int) -> bool:
	if i < 0 or i >= options.size(): return false
	select(i)
	if options[i].is_inside_tree(): options[i].grab_focus()
	return true


func confirm() -> void:
	if at < 0:
		if options.is_empty(): return
		# This moves the focus off the button too: it presses again when the same Enter comes up, and that must not take
		# what this one selected.
		select_by_key(0)
		return
	if not is_instance_valid(options[at]) or options[at].disabled: return
	if _chimed: options[at].set_meta("kit_sound", "primary")   # taken: the confirm latch, not a second chime
	options[at].fire()


func _words() -> String:
	var pair: Array = WORDS.get(_act, ["Choose One", "Take %s"])
	if at < 0: return pair[0]
	var said := T3.title_case(names[at])
	return "Confirm Choice" if said.length() > NAME_LIMIT else str(pair[1]) % said


func _show() -> void:
	for i in options.size(): options[i].set_selected(i == at)
	var said := _words()
	if said == _shown: return
	_shown = said
	Dialog.go(commit, said, _k)
	if at < 0: Dialog.quiet(commit, said, _k)
	commit.set_meta("finish", at >= 0)
