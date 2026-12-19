# Battle rules API (G1, for the G2 scene)

The battle rules live in `godot/rules/` (GDScript, a line-for-line port of the game's `battle.js`). They are golden-tested against the JS game on every turn (`tools/pc/parity.bat`).

The scene talks to the rules through one object, `battle_api.gd`. The scene never writes rules state:
- it sends **commands**;
- it reads **`view()`** to draw;
- it plays the **event stream** to animate.

Everything below is stable. A change to this contract lands in this file in the same commit.

## Setup

```gdscript
const API = preload("res://rules/battle_api.gd")
var api = API.new()
var err = api.load_rules()            # loads res://rules/data/tables.json (the game's data.js, exported); "" when fine
api.new_battle_scenario("s1")         # a test battle from rules/test/scenarios.json (s1 to s5 today), or a dict with the same fields
# or, from the campaign (G3):
api.new_battle(run, cfg)              # run = the campaign run dict (admiral, fac, sector, fleet of ships, relics, boons, flagUid ...)
                                      # cfg = {kind, fac, col, seed, obj, shape, map, dep, arch, mod, enemies?, campaign?, event_force?, alt?}
```

- **Fleet:** without `cfg.enemies`, `genEnemyFleet` uses the encounter budget, sector ship cap, archetype and modifier. Glasswrights use a heavy formation in place of swarm. If the cap blocks an otherwise affordable purchase, the remaining budget can upgrade generated escorts to elite without adding ships. Two or more carriers on your side (a carrier admiral or the hive aspect counts as one more) draw point-defence refits and a fighter screen.
- **Campaign battles:** pass `cfg.campaign = true` as campaign3d.js does. The rules then roll the mid-battle event (reinforcements for either side, or a solar flare) from the seeded generator; `cfg.event_force` forces one (`"reinf_enemy"`, `"reinf_ally"`, `"flare"`), as the campaign does in sectors at war. Both keys are removed from `cfg` before the battle starts.
- **Classic mode:** `cfg.alt = false` plays whole turns instead of alternating activations (the game's setup option). See "Classic mode" below.
- **AI level:** `api.R.AI_LEVEL` is `"veteran"` (the game's default) or `"standard"`. Set it before `new_battle`.
- **Opening state:** after setup, `api.phase` is `"player"`, and the event stream holds `round 1` and `side player`.
- **Deployment choices (issues 1870 and 2206).** Set `api.interactive_deployment = true` before setup for a human battle. The API pauses in `"deployment"` when a skill has legal choices. `view().skill_target` supplies the prompt, eligible ships (`id`, `name`, `q`, `r`) and the first pick. Send each ship ID to `pick_skill_target(id)`, or an empty string to skip. Iteration Swap and Casting Corrected swap the two chosen ships. Sworn Deployment and Deployment Read instead supply zone `hexes` (`q`, `r`, `open`). Choose a ship and call `pick_skill_hex(q, r)` with an open zone hex. Invalid picks keep deployment open. Round one is saved only after the choice or skip. Automated callers choose without a prompt.

## The turn flow (alternating activations, as the game plays by default)

`view().units[].captain` is a copy of CaptainData for a fleet ship, or null. `combat_report()` returns a separate copy of
`combat_events`, `ship_rollups` (keyed by battle unit ID), and `lost_ship_records`. A CombatEvent is one landed hit or
separate damage effect. Its timestamp is the 1-based event order in that battle. Applied damage is actual shield spend
plus applied hull, including temporary grown hull. A hull section shutting down the shield is not a second hit. Carrier
ships get credit for their wings' attacks, with the wing retained as the source unit. Hazards have no attacker ID.
The campaign records the captain XP earned at settlement without changing how XP is awarded. A fleet ship's killmail
is also copied into `RUN.timeline` at the kill.

`api.phase` is one of:
- `"deployment"`: waiting for a deployment skill choice before round one;
- `"player"`: waiting for the player;
- `"enemy"`: call `step()`;
- `"over"`: the battle has ended;
- `"halted"`: a hard stop (see "Errors and the hard stop" below); nothing more happens until the next `new_battle`.

1. **Player phase.** The player picks one of their ships that has not yet acted this round. The first command a ship receives makes it the active ship.
   - Ships move, then fire: once a ship has fired it cannot move, except Glasswright hulls, which may still use half the movement they had left, without climbing over or diving under. `reach()` and `view().units[].moveLeft` already account for it.
   - The active ship can move, fire each ready gun, use its ability and give an order until it is done.
   - The activation ends by itself when the ship has no movement left and no gun that can fire, or when it dies. Otherwise call `end_activation()` ("End activation").
   - With no ship active, `end_activation(id)` passes that ship ("holds position"). `end_activation()` with no id passes the turn when nothing is pending.
2. **Enemy phase.** `phase` becomes `"enemy"`. Call `api.step()` once per enemy activation; each call runs one enemy ship's whole activation and returns its events.
   - While enemy ships remain but you still have ships to act, the enemy acts once and play returns to you.
   - When your ships are all done, the remaining enemies act one per `step()`.
   - The round change (turn-start ticks: shields regenerate, fires burn, cooldowns tick) happens inside the `step()` that finishes the round, and its events come back with that step.
3. **End.** `phase` becomes `"over"` and the events end with `{t: "end", result: "win" | "loss"}`.

**Thinking during animation:**
- `step()` touches only rules state and returns plain events, so it is safe to run on a worker thread (`WorkerThreadPool`) while the scene is still animating the previous events.
- Every public function holds the API's lock (see "Threads" below), so the scene may keep calling `view()`, `ui_info()` and the rest meanwhile: such a call waits until the step finishes. To keep frames smooth, avoid calling into `api` every frame while a step runs; draw from the last `view()` instead.
- The rules run ahead of the picture; the scene plays the events at its own pace.
- That hides enemy think time behind the previous ship's animation. Worst think measured so far: 0.35 to 0.69 s per activation in the cloud on 10-against-10 battles; PC numbers come from `parity.bat` step 5.

## Classic mode (whole turns)

With `cfg.alt = false`:
- In the player phase every ship can move, fire, use its ability and take orders in any order; nothing ends by itself and `end_activation` does nothing.
- `end_turn()` ("End turn") ends your turn. `phase` becomes `"enemy"`: the enemy turn-start ticks happen, then call `step()` once per enemy activation, as in alternating mode. The game's `aiTurn` order is kept: the enemy's squadrons first, then each next ship picked by opportunity.
- The step that finishes the enemy turn also runs the new round: `round`, your turn-start ticks, your squadrons' swarm phase, then `side player`.

## Commands (player side, the same path the game UI uses)

All return `true` when the action happened. They do nothing (return `false`) when it is not the player phase, the ship is not the player's, it has already acted, or another ship is the active one.

| Call | What it does |
|---|---|
| `reach(id) -> Array` | Every end state the ship can move to: `{q, r, f, cost, t, path}`. `f` is the facing (0 to 5), `t` the turns used. Pass one of these to `move`. |
| `move(id, state, opts = {})` | Burn along `state.path` (thruster slips, reverses, climbing over rocks and diving under ships are in the path steps). `opts.late_fire = {weapons: [indices], target: id}` fires those guns at the target during the burn (those that can fire once the ship is there), as the game's attack-move does. |
| `attack_plan(id, target_id, weapons = null) -> {state, guns, of}` | The game's attack-move plan (ui3d.js `attackMovePlan`): the best reachable state from which the most of the given guns (default every ready gun but flak) reach the target, or null. Use it for the "tap an enemy out of reach" preview. |
| `attack_move(id, target_id, weapons = null)` | Burn to that state and fire on the way (`move` with `late_fire`). |
| `compute_reach(id) -> {states, map}` | The full reach: every end state, and `map` keyed `"q,r"` with the cheapest state per hex. A fresh copy. |
| `state_view(id, state) -> Dictionary` | A copy of the ship as it would stand at one of those states (position, facing, hexes moved), for previews and the threat map. |
| `in_reach(id, wi, target_id, state = null) -> bool` | Range, arc and line of sight for gun `wi` on the target, from where the ship is or from `state`. |
| `ui_info(id) -> Dictionary` | Everything one ship's buttons, tooltips and target markers need: which orders it can give, rotate, stance and Command; the ram run-up and its estimate; boarding targets with odds; the ability's ready state, whether pressing it would do something now (`ability.useful`, rules.gd `abilityUseful`) and target hexes (nova, blink, launch); `can_act`, the one answer to whether the ship can still do anything this activation (rules.gd `canStillAct`: a move left, a gun that can hit, a useful ability, boarding, ram or Brace; issue 2463), which the battle screen's auto end and End ship step read; and per gun, against every living enemy, range, arc, line of sight, hit chance, expected shield and hull damage and the damage multiplier. Fresh copies. |
| `threat_map(only_id = null) -> {"q,r": damage}` | The game's threat overlay (ui3d.js `computeThreat`): per hex, the raw gun damage every living enemy (or only `only_id`) could bring to it this turn from any hex and facing it can reach, guns ready now or next turn, in arc and in line of sight; best end state per ship, summed over ships. |
| `threat_both(only_id = null) -> {"dmg": {"q,r": damage}, "n": {"q,r": count}}` | #271: `threat_map` and, from the same pass, how many enemy ships (or only `only_id`) can bring guns on each hex next turn. `dmg` equals `threat_map`'s result (parity reads `threat_map`). Godot-only presentation query (the browser build is frozen): the battle HUD's reach hatching and danger badges. Cached per version like `threat_map`. |
| `preview_fire_at(id, wi, target_id, state) -> {hit, dmgMult, shield, hull, quad, rear, bears, range, inRange, inArc, blocked, reject}` | #271 / #4093: `preview_fire` as the ship would stand at one of `compute_reach`'s states (the planned hex: `stateView`, hexes moved included); `bears` is range, arc and line of sight from there with the gun ready; `range` is hexes from the planned hex, `inRange` checks `[1, w.r]`, `inArc` checks the gun's arc or `chaserArc`, `blocked` is whether `line_blockers` is non-empty, and `reject` is the first of `"range"`, `"arc"`, or `"blocked"` that fails (`""` when all pass). Returns `{}` if either ship is missing or `wi` is out of bounds. Read-only; never draws random numbers or bumps `version`. |
| `forecast_at(id, target_id, state) -> {range, quad, rear, blockers}` | #4093: planned-shot geometry whichever gun fires, as the ship would stand at one of `compute_reach`'s states: `range` (hexes to the target), `quad` (shield side struck, `0` prow to `3` port via `shieldQuad`), `rear` (whether that counts as its rear arc via `treeIsRear`), and `blockers` (copied `{q, r, kind}` array from `line_blockers`). Returns `{}` if either ship is missing. Read-only; never draws random numbers or bumps `version`. |
| `world_info() -> Dictionary` | `{biome, seed, shape, well}` for building the battlefield. |
| `can_fire(id, wi, target_id) -> bool` | Range, arc, line of sight, readiness. |
| `preview_fire(id, wi, target_id) -> Dictionary` | `{hit, shield, hull, quad, rear, can}`: hit %, expected shield and hull damage, the target's facing quadrant (0 prow, 1 starboard, 2 rear, 3 port). |
| `fire(id, wi, target_id, called_section = null)` | Fire weapon `wi`. `called_section` is `"prow"`, `"mid"` or `"eng"` for an aimed shot. |
| `ability(id, arg = null)` | The ship's ability. `arg = {hex: {q, r}}` for nova, blink and launch (launch also takes `kind`). |
| `order(id, kind)` | `"brace"`, `"full"` (full ahead), `"lock"` (lock on) or `"helm"` (an extra turn). |
| `ram(id)` | Ram the enemy ship dead ahead (needs a run-up). |
| `board(id, target_id)` | Board an adjacent enemy. True once the attempt is made, even when the target or the boarder dies before the boarders cross (a board event with result `lost`, issue 3837); false only for a rejected target. |
| `end_activation(id = null)` | End the active ship's activation, or pass ship `id`. Starts the enemy phase. (Alternating mode only.) |
| `end_turn()` | Classic mode only: end your whole turn. |
| `rotate(id, dir)` | Turn in place one step (`dir` = +1 or -1), costing one movement point and one turn (free for ships that pivot). As in the game, the ship becomes the active one even when it cannot turn; returns whether it turned. |
| `undo(id) -> bool`, `can_undo(id) -> bool`, `set_undo(on)` | Issue 1450 (R376): take back the ship's last move or turn, one per call, while nothing else has happened since: no shot, ram, boarding, ability, order, Command, dice drawn or other change anywhere in the battle (rules.gd `canUndo`, twin battle.js). Undoing the ship's first move also frees it, so another ship may go first. `view().units[i].undo` says when it is allowed. The battle version moves on, so every per-version cache is rebuilt. Emits `undo`. A new battle or a restored save drops what can be undone. `new_battle` turns undo on; a test scenario turns it on only with `undo: true`, and `set_undo(on)` sets it (the battle scene turns it on for `--scenario`). |
| `stance(id, st)` | A carrier's wing stance: `"strike"` (default), `"screen"` (wings stay within 2 hexes of the carrier, hunt craft first, shoot down torpedoes aimed at ships beside them) or `"hunt"` (4 hexes more leash, +20% against crippled ships, easier to hit). One free change per round; `view()` shows `stance` and `canStance`. |
| `can_command() -> bool`, `command()` | The Admiral's Command: once per battle, from round 1, during your phase, no ship needed. The game asks for a confirming second tap; that is UI only. |
| `ai_activate(id)` | The game's own player-side AI plays this ship's activation (the battle sim's `botUnit`: Command when it pays, ability, ram, the best move for its guns and the objective, boarding, every gun at its best target, brace when hurt; plus one turn in place when no gun bears), through these same commands. Use it for auto-play or a full-run bot. It stops when the activation ends; in alternating mode the enemy phase then starts as usual. (The enemy AI, `aiUnit`, only ever plays the enemy side in the game, so it is not offered for your ships.) |
| `wing_order(wing_id, target_id)` | A standing order for one of your squadrons: an enemy ship means strike it until it dies, one of your ships means guard it. Works any time before the end. The wing acts on it in its next swarm phase. |
| `command_or_ask() -> String`, `ask() -> Dictionary`, `answer(opt)` | Issue 529, the tree prompts. The screen's Command button: `"ask"` when a picked "you may" skill (data.js `TREE_MAY`) opened a yes or no prompt for this Command, `"command"` when the Command was given, `""` when neither. `ask()` (and `view().ask`) is the open prompt: `{kind: "may" or "role" or "rolechange", key, n (the skill's name), q (the one line), opts: [{id, n}], id (the ship, for roles), then}`; it lives in the rules state, so a battle kept mid-prompt comes back to the same prompt. `answer(opt)` answers it; after the last "you may" answer the Command is given. `command()` and the bot never ask, so they take each skill's old default (yes). |
| `roles_open()`, `change_role(id)`, `can_change_role(id)` | Issue 529, Roles Assigned at Hatching (the four Chorus B:0:0 picks). `roles_open()` opens the battle-start role prompt, one ship at a time (strike +10 aim, screen +10 evasion, mend 10% stronger repair and regrowth); every ship starts as strike until answered. `change_role(id)` opens the once-per-battle change prompt (the two other roles, or keep). `view()` units carry `role` and `canRole`. |
| `hurry()` | Enter or Space. Presentation only: the rules do not change. Play the queued events faster. |

**Selection** is UI state only: there is no rules call for it.

**Squadrons** (`squadron: true` in `view()`) are never activated by the player. Both sides' wings fly in the swarm phases at the start of each round (yours first), and the enemy's also act just before an enemy ship in `step()`. The Scramble Command gives every wing an extra strike at once. Launching a replacement wing is the carrier's `ability` (with `{hex, kind}`, kind `"fighter"` or `"bomber"`).

## Reading state: `view()`

`view()` is a plain copy, safe to keep and to read from any thread after a call returns. Ships move between `view()`s only through events.

```
{round, side, phase, over, arena, terrain: {"q,r": "rock"|"hulk"|"station"|"planet"|"neb"|"debris"|"storm"},
 cut: ["q,r", ...] (hexes cut away from the board), map: {map, shape, station?, planet?, wrecks?, deadstar?, holes?},
 obj: {type, score, escore, ...}, focus: id of the enemy fleet's current focus target or null,
 zones: {"q,r": "exit" | "texit" | "guard"} (objective hexes: breakthrough exits, the transports' escape row, the station's guard ring),
 hexes: [{q, r}, ...] (every playable hex of the board; the same read-only array every call, fixed at setup),
 units: [{id, side, tpl, name, cls, fac, size, squadron, q, r, facing, hp, maxHp, sh: [prow, starboard, rear, port] (each side's catch: pool x coverage, routing boost applied), shMax,
          shp (the one shield pool, R246: hits drain it, routing the struck side costs extra, empty pool drops every side at once),
          sec: {prow: {hp, max, broken}, mid: {...}, eng: {...}}, crew, crewMax, dead, fled, activated, active, braced,
          mp, turnsLeft, ab, abCd, abReady, burning, flagship,
          weapons: [{i, id, name, kind, arc, range, ready, cd, off}],
          moveLeft (movement still usable: after a ship fires only the Ithar fade allows half), fired, stance, canStance (carriers),
          anchor, inSync (Hegemony synchronized fire), rising (a Deathless wreck reassembling: the round it stands up, or null),
          hunter (the Hunter flagship), covered (id of the bracing Voidsworn neighbour covering it),
          undo (issue 1450: its last move or turn can be taken back now)}]}
```

- **Hexes** are axial `(q, r)`, pointy-top.
- **Facing** `f` points at `DIRS[f]` = `[[1,0],[0,1],[-1,1],[-1,0],[0,-1],[1,-1]]` (0 is +q, screen angle `f * 60` degrees).
- **Hex centre:** `x = HEX_W * (q + r/2)`, `z = -1.5 * HEX_S * r`, with `HEX_S = 10` and `HEX_W = 10 * sqrt(3)` (the game's scene3d spacing).

### Blocker explanations (presentation only)

`api.line_blockers(a, b)` returns copied `{q, r, kind}` dictionaries for blocked intermediate hexes on the same hex line used by combat sight checks. Pass shooter and target dictionaries from `view()`. Both endpoint hexes are excluded.

`api.entry_reason(id, q, r)` explains blocked terrain/set pieces, off-board cells, other ships, spent activations, brace, exhausted movement, or the lack of a route within the remaining movement costs. Use it after the reach query says a destination is unavailable. Blocker reasons include the kind and coordinates. Neither query changes rules state, consumes random numbers or bumps the API version; both hold the normal API mutex.

### Arrivals known at the start (presentation only)

`api.arrival_previews()` returns the ships the battle's mid-battle event will bring (issue 1289): today at most one, the
reinforcement (`reinf_enemy` or `reinf_ally`), as a view-like `{id, side, tpl, fac, cls, size, facing, squadron, flagship,
hp, maxHp}` with the hull the event will make (the faction's cheapest hull, `cheapHull`). Empty when there is no such event
or it has fired. The battle builds that hull under its loading cover (render/arrival_warm.gd). It does not change rules
state, consume random numbers or bump the API version; it holds the normal API mutex.

## The event stream: `take_events()`, and the return of `step()`

Events come in order. Every event has a `t` (type) and plain fields; ids are ship ids from `view()`.

| `t` | Fields | Meaning |
|---|---|---|
| `round` | `round` | A new round begins (turn-start ticks follow as `tick`, `burning`, `death` ...). |
| `side` | `side` | `"player"` or `"enemy"` is now acting. |
| `activation` | `unit, side` | This ship (or squadron, in a swarm phase) starts its activation. |
| `move` | `unit, path, late_fire` | Animate the burn along `path` (steps `{q, r, f, rot?, slip?, rev?, over?}`). With `late_fire`, the ship's shots that follow are fired on the move (start them about two-thirds of the way through the burn). A turn in place is a one-step path with `rot: true`. |
| `fire` | `unit, weapon, weapon_id, kind, arc, name, target, shots: [bool], pd, quad` | One weapon's volley: one entry per shot (hit or miss). `pd` is rockets shot down by point defence; `quad` is the target facing hit. |
| `hit` | `unit, target, quad, section, shield, hull, crit, weapon?, fx_look?, absorbed?, regenLock?` | One landed shot: shield damage absorbed, hull damage taken, which section, whether it was a critical, plus additive `weapon`, `fx_look`, and `absorbed` (true when shields/plating absorbed the whole hit). `unit` can be null for station guns. Optional `regenLock: true` means the hit applied an ion regeneration lock. |
| `regen_unlock` | `unit` | The ship's side started its turn and consumed the ion regeneration lock. |
| `shield_down` | `unit, quad` | That facing's shield is gone. |
| `section_down` | `unit, section` | `"prow"` (forward guns silenced), `"mid"` (broadsides and shield generator), `"eng"` (engines crippled). |
| `system` | `unit, text` | A critical knocked out a system ("Engines hit", "Shield generator down", "<gun> knocked out", "Fire on deck"). |
| `burning` | `unit` | The ship is set on fire. |
| `tick` | `unit, kind, hull` | Turn-start damage: `"fire"`, `"acid"`, `"tidal"` (dead star), `"storm"` (ion storm, shields only). |
| `pulled` | `unit, from, to` | The Hollow Sun's gravity dragged the ship one hex. |
| `ability` | `unit, ab, hex` | An ability fired (evasive, reload, focus, phase, frenzy, overburn, regrow, reclaim, ionpulse, blink, surge, launch, nova). |
| `wing` | `unit, parent, kind, q, r` | A squadron appears next to its carrier (opening wings, a launch, Scramble, the enemy's fighter screen). `kind` is the hull id: fighter, bomber or spore. |
| `blink` | `unit, from, to` | An Ithar phase jump: the ship vanishes at `from` and appears at `to` (no path). |
| `order` | `unit, order` | brace, full, lock or helm. |
| `ram` | `unit, target, path, dmg, recoil, soak, section` | The ram run-up and impact. |
| `board` | `unit, target, result, kill, loss` | `result`: `"capture"` (the ship changes side), `"overrun"` (flagships and your ships hold the bridge), `"scuttle"`, `"raid"`, or `"lost"` with `why` (`"target"` or `"boarder"`): an on-board effect killed that ship before the boarders crossed; the attempt stays spent and `kill`, `loss` are 0 (issue 3837). |
| `command_warning` | `side, id, round, unit` | The enemy flagship announces its Command for next round. |
| `command` | `side, id, tier, unit` | A Command fires (barrage, hunt, iron, restore, surge, scramble). |
| `death` | `unit, cause, by` | Play the death; `cause` picks the look: `cut` (lance), `big` (torpedo, ram), `flay` (gauss), `melt` (acid, spines), `dark` (burn-out, lucky battery hit), `tidal`, `blast`. |
| `wreck` | `unit, q, r` | The hulk stays on the board as blocking terrain. |
| `fled` | `unit` | The ship left the battle (escorts fleeing, a breakthrough, a convoy getting through, a Hunter withdrawing). |
| `log` | `text, kind` | A battle log line, word for word as the game writes it. `kind` is the game's colour class: `p` (good for you), `e` (bad for you), `s` (a success), `x` (neutral), `ember` (warnings), or null. |
| `float` | `unit, text, color, dy` | A floating callout over a ship, word for word and in the game's colour ("\u221212 hull", "Shields down", "Critical", "Braced", ability names, boon names). `dy` is the game's vertical offset in pixels (negative is higher; null means 0). |
| `risen` | `unit, q, r` | A Deathless wreck reassembles (the endless legion). |
| `stance` | `unit, stance` | A carrier's wing stance changed. |
| `hunter_signature` | `kind` | Your Hunter's faction behaviour fired (R42, for his battle voice): `challenge`, `duel`, `line` (at setup), `flee_battle` (he withdraws; his ships then leave as `fled`), `reinforce` (the round 3 reinforcements are his). `B.hunterSigs` keeps them with the round, `B.hunterFound` the weaknesses found in this battle (with a log line each). |
| `undo` | `unit, q, r, f, active` | Issue 1450: the ship's last move or turn was taken back; it now stands at `q, r` facing `f` (snap it there). `active` false: no ship is mid-activation any more. |
| `end` | `result` | The battle is over. |

Structured combat events (emitted by `rules.gd` via `emit_structured()` onto both `R.events` and an independent bounded queue `R.structured_events_q` capped at 512 entries):

- Set `api.structured_events = true` to receive structured events inline from `take_events()` in emission order. When `structured_events` is `false` (default), `take_events()` omits them so legacy consumers stay unchanged.
- Call `api.take_structured_events()` at any time (before or after `take_events()`) to drain `R.structured_events_q` independently without disturbing `take_events()` regardless of `structured_events`. The structured queue is cleared on `new_battle`, `restore_round`, and `undo`.

| `t` | Fields | Meaning |
|---|---|---|
| `heal` | `unit, amount, source, hp, maxHp` | Hull repair or regeneration (player or enemy: `hull_regen`, `spore_regen`, `eclipse_regen`, `damcon`, `feed`, `frenzy`, `regrow`, `reclaim`, `feast`, `brood_repair`, `martyr`, `restore`, `warlord_run`, `tide_end`, `m3_repay`, `m3_regrow`). |
| `shield_regen` | `unit, amount, source, shp, shMax` | Shield recharge (`turn_regen`, `storm_regen`, `ith_charge`, `surge`, `bastion`, `cmd_iron`, `unbreakable`). |
| `status_apply` | `unit, kind, turns, value` | Status applied (`fire`, `acid`, `shred`, `pyre`). |
| `aoe_blast` | `kind, origin, faction, targets: [{unit, hull, shield, absorbed}]` | Area or chain effect (`e_spread`, `chain_boom`, `pyre_nova`, `ram_splash`, `ionpulse`, `arcs_warm`, `station_fire`). |
| `reflect` | `unit, from, kind, hull, hp` | Reflected damage back to attacker (`mirror` or `riposte`). |
| `self_burn` | `unit, source, hull, hp` | Self-inflicted or lingering hazard hull damage (`coolant` or `burn_stays`). |
| `death_save` | `unit, kind, hp` | Lethal hit prevented or avoided (`last_stand`, `phylactery`, `reanimate`, `fold_miss`). |

Presentation events (no rules meaning; draw them or not):

## Threads (Oct 26)

- **One lock for everything.** Every public function in `battle_api.gd` is a thin wrapper: lock (a recursive `Mutex`), run the body, check for errors, unlock. A call from another thread waits for the one running; nobody reads half-changed state. `step()` and `threat_map()` on a worker thread are fine.
- **No shared scratch state in the maths.** `jsm.gd` converts floats with a fresh 8-byte buffer per call (the old shared static buffer was a data race).
- **`version`** goes up after every call that can change the battle (commands, `step()`, `end_turn()`, `new_battle`). `ui_info(id)` and `threat_map()` are cached per version, so asking again before anything changes is instant. Both still return fresh copies.
- **Checked by** `rules/test/thread_test.gd` (in `parity.bat` and `run_parity.sh`): s4 and s23 played twice, once on one thread and once with every `step()` on a worker while the main thread calls `view()`, `ui_info()`, `threat_map()`, `compute_reach()` and `preview_fire()`; both runs must end identical.

## Round-start snapshots (issue 1451, Nov 21)

- **`round_saves = true`** (set before `new_battle`; campaign battles): at the start of every round (round 1 right after setup, then after each round-start tick, swarm phase and round hook, when the player is about to act; Classic mode too) the whole rules state is packed into `round_snap` (bytes, `battle_snapshot.gd`): the run, `B`, the arena, board cut-outs, terrain meta, ids, AI level, the API's own turn state and the shared random stream (`JSM.rng_s`). `round_snap_round` says which round it holds and may be read without the lock. Packing keeps shared containers shared (a unit in `B.units` and `B.aiFocus`, a campaign ship in `RUN.fleet` and in its unit) and numbers bit for bit.
- **`take_round_snapshot()`** returns `{round, bytes, size, fp, ms}` (or `{}`), `fp` being `snapshot_fingerprint()`: the snapshot version, the tables and rules sources and the build commit when present.
- **`restore_round(bytes, size, fp)`** on a fresh API after `load_rules()`: returns `""` or why not (other rules, a damaged copy). The battle is then at that round's start with the player to act, and `take_events()` gives `round` and `side`, as at any round start. From there it plays exactly as the battle that was saved (`campaign/test/round_save_stress.gd`).

## Errors and the hard stop (Oct 26)

- GDScript has no exceptions: a runtime error returns from the failing function with a default value and play goes on with a wrong number. The API counts script errors raised inside `res://rules/` during each call (a Godot `Logger`), and reads `R.not_ported` (an unported rule, or an unported maths branch in `jsm.gd`).
- **`hard_stop`** (default: on in debug builds, off in release builds; set `api.hard_stop = true` for bot runs): any such error halts the battle. `phase` becomes `"halted"`, `view().halt` says why, one event `{t: "halt", why}` is emitted, and every command and `step()` does nothing until the next `new_battle` / `new_battle_scenario`. The lock is always released, because the wrapper's unlock runs even when the body failed.
- With `hard_stop` off the error is still logged, and play goes on.
- **The battle config** is checked at `new_battle`: the string fields (kind, fac, obj, shape, map, dep, arch, mod, verb, event_force, biome, approach, arena) must be Strings or null, seed and col numbers, enemies an Array, hunter a Dictionary. A wrong type is reported in `api.cfg_errors` (and as an error, so a hard stop halts) and the field is dropped. Without a known `fac` the battle cannot be set up and halts even with `hard_stop` off. A generated fleet without `col` uses column 3. `alt` may be any value: only `false` means Classic mode, exactly as the game's `cfg.alt!==false` (a Dictionary used to stop the call; s41 covers it).
- Inside the rules, `R.js_eq(a, b)` (JS `===`) and `R.js_false(x)` (`x === false`) compare untyped values safely: GDScript's `==` stops the call when the two sides have different types (a Dictionary against `false`, a String against a number), except against `null`, int against float and String against StringName.

## Determinism (audit items, Oct 26)

- **Ship ids** are deterministic: `x0` followed by a counter that starts at 1 for every battle (the JS oracle pins `Date.now()` to 0, so its ids are the same). No timestamp exists anywhere in rules state or in the hash.
- **Sorting:** every sort in the rules is a stable merge sort with the JS comparator (`JSM.ssort`, matching JS's stable `Array.prototype.sort`). Ties keep their insertion order, which is itself deterministic, so every ordering has a total tiebreak.
- **Randomness:** all rules randomness comes from the game's seeded PRNG (`JSM.rnd`). Cosmetic randomness in the scene must use its own generator, never `JSM.rnd`.
- **Maths:** sin, cos, atan2, exp, hypot, round and pow are V8's exact algorithms, so results are identical on every machine. Every fdlibm branch is ported (infinities, exp overflow and underflow, V8's exp(1) special case, pow with huge exponents and subnormal results, and since Oct 27 sin and cos of any size through V8's big-argument reduction).
