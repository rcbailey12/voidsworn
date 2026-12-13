# Blind Rey leg, issue 3428 (balance pass groundwork)
# Chair's own analysis from godot/rules/data/tables.json and the saved sim
# records on main, Dec 8, 2026, before any outside leg was read. All numbers
# computed locally from the repo files; method stated with each number.

## What the saved data can and cannot support

The saved battle set (godot/rules/test/saved/records, s-series) holds 58
battles. The player side is Sunward (voidsworn) in 44 of them; the other
five factions have 1 to 4 player-side battles each. Per-faction player win
rates from this set are therefore meaningless except for Sunward: 21 wins
in 44 battles, 47.7%. Anyone quoting a saved win rate for another faction
is quoting noise, and the groundwork report must say so.

Enemy-side coverage is better and points the same way as the owner's
report. Player win rate by enemy faction across the 58 battles: vs Ithar
(Glasswrights) 6 of 6, 100%; vs Hegemony 14 of 28, 50%; vs Corsair 5 of
10, 50%; vs Chorus 4 of 7, 57%; vs Eclipse (deathless) 1 of 6, 17%; vs
Sunward 0 of 1. Small samples (n = 6 for the two extremes), but the two
extremes are the two factions everyone already suspects: Glasswrights are
too easy to beat, Eclipse too hard. Directionally consistent, not proof.

## The Glasswright claim, checked

Ryan, Dec 7, 2026: Glasswrights run about 14 points under Standard. Read
as a win-rate gap at Standard difficulty (the standing baselines are
40.8% Veteran and 70.8% Standard from the paired-sim work), the saved set
cannot confirm or refute it: Ithar has 3 player-side battles in the saved
set. What the tables do show is that the weakness is not a pricing gift
waiting to be taken back. Ithar hulls are the most expensive in their
classes among the five non-Eclipse factions (Frigate 110 against 45 to
120 across factions; Destroyer 205; Cruiser 350; Carrier 410), and
FAC_PRICE charges Ithar a 1.3x multiplier on Frigates and Destroyers,
1.15x on Cruisers, 1.1x on Carriers. Glasswrights pay premium prices and
still lose: the gap lives in output per point (weapons, abilities,
survivability), not in the price table. Any fix that only raises their
prices makes it worse; any fix that only cuts prices fights the faction's
elite identity, which Ryan has ruled stays. The fix space is output-side:
hull stats, weapon fit, or the faction ability.

## Price identity by faction (FAC_PRICE multipliers, tables.json)

- Hegemony: no modifiers at all (the baseline).
- Sunward: Carrier 1.1x only.
- Corsair: Frigate 0.8x, Destroyer 0.85x, Cruiser 1.05x, Carrier 1.15x
  (cheap swarm front, pricey top end).
- Chorus: Frigate 0.65x, Destroyer 0.75x, Cruiser 1.0x, Carrier 1.2x
  (the cheapest small hulls in the game).
- Ithar: Frigate 1.3x, Destroyer 1.3x, Cruiser 1.15x, Carrier 1.1x.
- Eclipse: Frigate 1.55x, Destroyer 1.6x, Cruiser 1.65x, Battleship 1.7x
  (premium everything, paired with the 17% player win rate against them:
  the premium is not buying safety for the player).

Hull base costs tell the same story: Eclipse's line runs 120/230/455/695
against Hegemony's 60/110/210/310. Eclipse pays roughly double per class
and is still the hardest opponent in the saved set.

## Outliers the chair would put to the council

1. Eclipse overall strength (enemy-side 17% player win rate, n = 6;
   premium prices already charged, so the lever is output or the faction
   mechanics, not price).
2. Glasswright overall weakness (enemy-side 100% player win rate, n = 6;
   premium prices; fix must be output-side and keep them elite).
3. Chorus small-hull pricing (0.65x/0.75x): the cheapest frigates and
   destroyers in the game; whether the swarm discount is earned by their
   stats is a sim question.
4. Sunward player-side 47.7% across 44 battles sits between the Veteran
   (40.8%) and Standard (70.8%) baselines; the saved set mixes sectors
   and difficulties, so this number mostly proves the saved set is not a
   balance instrument. The pass needs fresh paired sims, which is what
   the sim plan is for.

## Dependencies (must land before numbers move)

- Issue 3111 run 2 (R560: range cost about -2%/hex, torpedo evasion 1.5x,
  hit % display): changes every hit probability in the game; any balance
  measured before it lands is measured on the old math. It goes first.
- Issue 3164 (the paired Godot measurement of PR 3161's hit-odds change)
  is still unrun: it waits on Ryan's PC and his pin call. Its result is
  the template and the baseline method for this pass.
- Any open job that changes hull stats, weapon tables or faction
  abilities moves the target; the report should enumerate the open
  balance-affecting issues at writing time and re-check before the pass
  starts.

## Sim plan sketch (for the council to sharpen)

Use the Godot balance sim (godot/rules/sim/balance_sim.gd), never the
frozen browser sim. Order: (1) fmatrix at Standard and Veteran, all six
factions both sides, enough battles per cell that a 3-point gap is
visible (the 3164 spec used seeds 1 to 240 per difficulty in run mode;
fmatrix with a similar count per cell is the comparable instrument);
(2) campaign runs per faction for the perk/captain/admiral layer, since
battles alone never see progression effects; (3) only then the outlier
fixes, re-measured with paired seeds (PAIRSEED + compare_trials.js) so
each fix is judged against its own control. CPU time is a PC question;
state it as battles x measured seconds per battle from a short timing
probe, never as a guess.
