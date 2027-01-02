# Balance

The headless Godot balance simulator measures single battles, reward carry, faction matchups, and full campaigns.
[Simulator guide](../../godot/rules/sim/README.md)

Use `campaign` or `campaignrewards` to measure a player ability. Set `PFACTION` to the faction id you want to field,
such as `eclipse` for Eclipse or `chorus` for the Chorus (an old id such as `deathless` still works, R590). Leave it unset
for a row per faction in each cell.
Set `ONLY_BOSS=1` for the boss cells and the elite comparison.

**Default difficulty and objectives (issue 4049, tuned Package 3A).** Campaigns, isolated battles and text
playtests use the same rules. Experimental mode remains a separate map trial. Saves with or without the old
`balancePack` flag continue under these defaults. The simulator accepts the old `BALANCE_PACK` and
`--balance-pack` values for compatibility. None of them disables these rules. The numbers live in
`godot/rules/rules.gd` and `godot/campaign/campaign.gd`. Run `godot/campaign/test/pkg3a_4049_check.gd`
to check the defaults, old saves and map previews.

- Hunt and Flagship (never a boss fight): the enemy flagship takes 1.35 times hull and shields. Its escorts give it no
  hidden protection (the round 1 damage cut went with issue 4148 C4), so its death ends the fight at once. Position does
  that job since issue 4397, below.
- Elites: budget 1.15, 1.18 and 1.18 times a battle's by sector (was 1.05); their ships take no extra hull in any
  sector. Each elite stop rolls its two-piece salvage offer when the sector is made, on a side stream seeded from the
  campaign stream's state without advancing it. Offers differ across elites while the pool allows. The Logbook
  has left the drop pool in every sector. The map keeps the seed (`pkg3aSeed`). A Hunter fight away from an elite or
  flagship stop is an elite fight, so it offers a pair too, rolled from that seed and the stop's id: the stop he starts on
  and any stop a full clock moves him to. The map card, the Hunter callout, the route row and route details, and the text
  playtest show it. Entering the fight locks the pair; a piece taken since is replaced by an ordered scan, never a random
  draw, taking first a piece no other unvisited elite shows, and the win offers exactly that pair.
- Relay: while you hold the relay or have a ship within 3 hexes, the two nearest enemy capitals score closing on it at
  3 per hex times urgency, raised by half per point you hold (up to 2), plus 18 on the ring. Once you have scored, a third
  joins while fewer than two of them are on the ring, and urgency gains 0.5. An enemy on the ring makes no post-volley
  fade, blink or ram off it.
- Breakthrough: the block pull grows 30% a round; a warning in round 2; pursuit waves behind the fleet in round 3 (1
  hull) and round 5 (2 hulls), which run the fleet down; enemy capitals gain 1 movement from round 3 and 2 from round 5.
  Getting ships out pays a 40% bonus, at least 35 credits or biomass.
- Bosses move 1 extra hex in round 1 and press forward in rounds 1 and 2 (threat weight 0.75, a pull of 1.5 per hex
  toward your fleet). A boss warns one round before its Command. It waits for damage it can repair or a chance to
  attack, depending on the faction, and gives the warning by round 3. A repair on full hull banks no
  temporary hull (`PKG3A_BOSS_TEMP_HULL` is 0; a banked hull would fade at the boss side's next turn start). Hull and
  damage: Sector 1 1.20 and 1.12, Sector 2 1.30 and 1.18, Sector 3 unchanged.
- Enemy ships weigh objectives, return fire after guns reload and the risk of exposing their stern. They save abilities
  for useful shots, escapes and rams. Heavy bow guns and spinal cannons favour valuable targets in their arc.
  Escorts leave room for two-hex ships to advance and turn. Veteran checks the target's shields before calling a
  section. Armed ships can ram before firing. They accept fatal recoil only to destroy a ship worth more command
  points, and never sacrifice a boss or flagship.
- Attrition: the free patch after a win is 11% of max hull (was 15%). A retreat moves the Hunter's clock one step at his
  own rate (the retreat window shows the exact step, and a Hunter the window cannot read moves no clock), after the
  retreat's hull strain. Sector 3 fights follow 1.000,
  1.000, 1.010, 1.030, 1.050, 1.065, 1.080 across the columns instead of the dip (a boss fight's escorts use 1.0); the
  isolated sim cells, which size fleets by power, get the same change relative to the old curve.
- First measure, of the first boss hull and damage numbers (1.45 and 1.35, 1.70 and 1.55) alone before the other boss
  changes above joined them (Sunward Crusade only, Veteran, `campaignrewards 10`, `PAIRSEED=0`, `CSEC=1,2`): the Sector 1
  boss went from 100% wins and 64% hull left to 90% and 56%, the Sector 2 boss from 100% and 81% to 100% and 62%. The
  later tuning pass below superseded those values.
- Dialed back (Ryan, Dec 17 2026). The first full pack (elite budget 1.18, 1.20 and 1.22 with 1.04 and 1.08 elite hull,
  the boss numbers above, 12% boss temporary hull, a 7% patch) dropped the overall win rate from 25.8% to 10.8% in a
  132-campaign and 720-trial A/B: Sector 1 losses rose from 15 to 37 and boss timeouts from 1 to 8. The numbers in the
  bullets above soften that stat stack; the progression, rewards and objective fixes are unchanged.

The eight admiral changes in issue 4049 also apply to Mastery I, which replaces the base doctrine. Issue 4076 later
reworked Red Wake and Mending Throng at both levels (see "Chorus and Eclipse pass" below).
In that earlier issue 4049 pass, Nine-Weld kept his speed with a 5% damage bonus. Vorn adds damage
and shields. Maren gains protection in formation and deals extra weapon damage even after moving. Mott adds
wing and weapon damage. Brin gains stronger shields, recharge and weapon damage. Seveth gained hull, a stronger
brace and 24 counterfire damage. Those Nine-Weld and Seveth figures are the issue 4049 base doctrine values. Issue 3765
has since raised them (next paragraph), and on main Mastery I gives Nine-Weld a 10% damage bonus and Seveth 35
counterfire damage.

Issue 3765 updated the base bonuses to +8% damage for Nine-Weld (`grax`), 28 counterfire damage, +15% hull
and +10% ship weapon damage for Seveth (`khepra`), and +25% wing damage and +10% shields for Reyes.

Use matching `PAIRSEED`, difficulty, mode, cell filters, and battles per cell for both arms. Give each arm a distinct
`SIM_ARM` label and save its output through the `TRIALS_COMPLETE` line. Run
`node godot/rules/sim/compare_trials.js <control-log> <treatment-log>` to check both trial counts and matching keys
before printing paired deltas. Report the ability id, the seeds where it fired, and the counts from those `TRIAL`
rows with the result. Use firing evidence from the arm that received the ability change.

## Chorus and Eclipse pass (issue 4076, Dec 18 2026)

Issue 4076 cuts the Chorus economy, lifts the Eclipse economy and early Veteran survival, and reworks two Chorus
admirals. Both tables carry every number below. `HULLS.cost` already includes the shop multiplier (`SHOP_DISCOUNT`),
rounded to the nearest 5, so change each variant with its base hull. Keep `val` and the `FAC_PRICE` class ladder, so
ordinary hull valuations, prize scrap, ransom, strip value and Cinder Line prices stay the same for every faction.
Eclipse core recovery (`LATE_SHOP.core`) does change: it drops from 20% to 15% of `val`. A Flare (`val` 225) now costs
34 to restore from its core instead of 45 (before market modifiers), and the resale cap on a regrown Flare drops from
45 to 34 with it, while its ordinary scrap stays 79.

| Change | Before | After | Why |
|---|---|---|---|
| Chorus shop multiplier | 0.98: hulls 45, 120, 185, 365 | 1.40: hulls 65, 170, 265, 520 | Chorus bought about 19 hulls and 7 Mk upgrades a run |
| Chorus kill biomass (`BIO_KILL`) | 8 a kill, cap 50 | 8 a kill, cap 40 | five kills pay in full; a sweep no longer buys a whole drone |
| Red Wake (`razormaw`) | +1 turn, +5% rear hits; Mastery I +1 turn, +7% | +16% rear hits; Mastery I +20% | the blanket turn multiplied across every cheap drone |
| Mending Throng (`mending`) | 1% regrowth, +8% to wounded prey; Mastery I 2%, +10% | +1 flat regrowth, +8%; Mastery I +1, +10% | 1% rounds to 0 on a 46 HP Mk I bud-drone |
| Eclipse shop multiplier | 1.10: hulls 120, 250, 455, 695 | 0.80: hulls 90, 180, 330, 505 | unshielded hulls cost the most per command point |
| Eclipse core restore (`LATE_SHOP.core`) | 20% of value | 15% of value | cheaper recovery after early losses, before market modifiers |
| Ostrel (`anuket`) start | 2 Flares, 2 Motes (6 CP) | 2 Flares, 3 Motes (7 CP) | a fifth hull for flanking, three command points still free |
| Seveth (`khepra`) start | 2 Flares, 2 Motes (6 CP) | 3 Flares, 1 Mote (7 CP) | more hull to brace, three command points still free |

Red Wake's command, Thermal rush, still grants +1 turn for its round. The flat `hullRegen` key is the one the spore
relic already uses, inside its effect cap of 30. Persona sims (`PERSONA=turtle` or `capital`) count `hullRegen` as a
defensive pick, like `hullRegenPct` (`godot/rules/sim/sim_personas.gd`).

Measured with `balance_sim run 11`, `PERSONA=tactician`, `PAIRSEED=0` (seeds 1 to 11), one cell for each `PFACTION`
and each `AI` difficulty, fresh profiles, against main `77a6ae859`. Each row is 20 full campaigns, 10 on Standard and
10 on Veteran. Concessions count as non-wins. The sim is deterministic: the same seed on the same tables gives the
same record.

| Fleet, seeds | Wins | Standard | Veteran | Hulls bought | Mk bought | Run timeouts |
|---|---|---|---|---|---|---|
| Chorus 2 to 11, before | 14 (70%) | 8 | 6 | 18.8 | 7.0 | 0 |
| Chorus 2 to 11, after | 9 (45%) | 5 | 4 | 10.0 | 3.0 | 0 |
| Eclipse 2 to 11, before | 7 (35%) | 6 | 1 | 6.7 | 0.4 | 0 |
| Eclipse 2 to 11, after | 10 (50%) | 6 | 4 | 7.0 | 2.4 | 0 |
| Chorus 1 to 10, before | 13 (65%) | 8 | 5 | 18.8 | 7.4 | 0 |
| Chorus 1 to 10, after | 9 (45%) | 5 | 4 | 9.8 | 3.1 | 0 |
| Eclipse 1 to 10, before | 7 (35%) | 6 | 1 | 6.6 | 0.5 | 1 |
| Eclipse 1 to 10, after | 9 (45%) | 6 | 3 | 7.0 | 2.3 | 0 |

Eclipse still ended four Veteran runs in Sector 1 on seeds 2 to 11 (one defeat, three concessions), so its early
Veteran game is the next lever if it needs one. In `run` mode the seed picks the admiral
(`admirals[posmod(seed - 1, n)]`), so a per-admiral rate mixes the doctrine with that seed's map. A doctrine question
needs a forced-admiral run on the same seeds. The issue's all-faction check (120 campaigns, six fleets) is a separate,
larger run.

## Hit chance (R560)

Ryan's Dec 6 pick (issue 3111 run 2) keeps hit odds readable and makes distance count. `R._hitChance_raw` in
`godot/rules/rules.gd` builds the chance from these parts, and `R.hitWhy` lists the same parts in the firing tooltip:

- Weapon accuracy plus crew aim, plus or minus the lock or full-ahead modifiers.
- **Distance.** Each hex past the first costs `RANGE_STEP` points (2, `tables.json`), up to the gun's best range
  (`opt` plus any long-aim bonus). Past best range the older falloff adds on top. Guns that ignore falloff skip both.
- **Target evasion** times the weapon's `evMult`. Torpedoes, heavy torpedoes and star torpedoes use 1.5 (it was 2).
  Big hulls have little or no evasion, so they stay easier to hit than escorts at the same distance.
- Cover, storms, squadron, still or fast-moving target, sync, marks and tree skills, then the 5 to 95 clamp and Surge.
- Two-hex ships are measured to their nearest hex.

Balance changes to these numbers apply to every faction at once. Rerun the parity results and a paired `fmatrix` or
`run` sim after any change, and report the per-faction deltas.

## Early encounters, overkill and the vault (issue 4397, Playtest 8)

- **The objective is settled before anyone is placed.** `resolve_objective` in `godot/rules/rules.gd` turns a Decapitation
  with fewer than three ships into a Hunt (a plain fight around a boss), then the map is drawn for that objective. The new
  map uses its own dice, so the fight's rolls do not move.
- **A Hunt's escorts start in front.** The quarry starts about 9 hexes out (it was 5) and its escorts about 6 (they were 12).
  The numbers are `HUNT_GAP` and `HUNT_SCREEN` in `godot/rules/map_gen.gd`. Map trials keep the old opening.
- **No fight sends a lone lead ship.** The first ship picked leaves room for the cheapest hull that is not a carrier. Boss
  fights have their own escort budget and skip this.
- **Overkill is for show.** Damage numbers, the log, kills and `dealt` keep the raw blow. A captain's record and experience
  add up `hull_applied` from the battle's hit record, which already books a wing's hits to its launch ship. A hit that pays
  less than that carries `hull_credited`. Fires, acid, blasts, ram shockwaves, recoil and reflections carry 0, so they pay
  nothing whatever else that ship did. Plating and grown hull pay nothing, as before. Chorus bites and Thermal rush regrow
  only from hull the target had left.
- **A flagship's vault leans toward the fight and the fleet.** Each live piece in `RELICS` names the factions it comes from
  (`src`) and the builds it suits (`fit`). The tags are the fleet kit in `fleetKit()`, plus `wide` (four or more ships) and
  `active` (three or more ships with an ability to use). The vault offers one piece from the beaten faction, one that fits
  and one open slot. Within a slot a piece weighs 1, plus 2 for the faction and 2 for the fit. A short pool offers what is
  left. Elite previews are unchanged.
- **A Hunt is a fight now, so campaigns got harder.** 540 paired Standard fights a row, same fleets and seeds (simulator
  reference fleets, columns 1 and 4 and elite 4 in every sector):

  | Fight | Won outright | Quarry escaped | Lost | Hull left | Rounds |
  | --- | --- | --- | --- | --- | --- |
  | Hunt, old opening | 99.1% | 0.7% | 0.2% | 93.3% | 1.3 |
  | Hunt, new opening | 77.2% | 8.0% | 14.8% | 62.8% | 3.8 |
  | Plain battle | 73.0% | none | 27.0% | 48.9% | 4.7 |

  Over 480 paired campaigns (`PAIRSEED` 0 and 1000, 40 a cell) Standard wins went from 48.3% to 42.5% and Veteran wins from
  27.9% to 23.3%. Standard fell under the R576 band; the Standard retune below put it back. The Standard faction spread
  was already 40 points and still was. Sector 1 took 27.6% of losses. The band was last met with near-free Hunts in it. No difficulty number moved here.
- Checks: `godot/rules/test/playtest8_encounter_check.gd` and `godot/campaign/test/playtest8_rewards_check.gd`.

## Eclipse battleship release (issue 4405, Playtest 8)

- **Totality (`d_totality`, art `E15`) is in play:** 6 CP, 260 hull, 505 credits. Eclipse yards sell it once Battleship
  hulls are unlocked. Eclipse fleets draw it from the roster by CP, with no cap of its own.
- **Heavy and carrier fleets are where it shows.** Eclipse has no carrier, so a carrier fleet rolls as a heavy one, and a
  heavy fleet opens with the biggest hull it can pay for. Light swarm fleets never take it. The most in
  one fight was four, in a heavy fleet. An Eclipse Hunter now flies it too, because he takes his faction's biggest hull.
- **How often you meet it:** 106 of 224 Eclipse fights (47.3%) and 63 of 120 campaigns. By sector 27.4%, 68.5% and 53.6%.
  Heavy 93.8%, carrier 100%, mixed 34.0%, swarm 0%. Fresh profiles, `balance_sim run 10`, `PAIRSEED=0`.
- **What it did to wins:** 120 paired campaigns, old table against new. Standard went from 28 to 25 of 60 (46.7% to 41.7%)
  and Veteran from 17 to 16 of 60 (28.3% to 26.7%). Three runs turned into wins and seven into losses, so this is too small
  a sample to call. No difficulty number moved here. The Standard retune is its own change, next section.
- Check: `godot/rules/test/totality_1423_check.gd`.

## Standard retune (issue 4413, Playtest 8)

`RAMP.std` in `tables.json` drops from 0.97 to **0.86**, so Standard enemy fleets get about 11% fewer command points in
every sector. `RAMP.late.standard` stays 1.15, `RAMP.vet` 1.27 and `RAMP.late.veteran` 0.88. Nothing else moved.
Issue 4572 (next section) has since moved `RAMP.std`, `RAMP.vet` and `RAMP.late.veteran`.

Measured with `balance_sim run`, fresh profiles, `main` `bde690eed` against the retune on the same seeds. Standard is 80
campaigns a fleet (`PAIRSEED` 0, 1000, 2000 and 3000, 20 each), Veteran 40 (`PAIRSEED` 0 and 1000).

| Measure | Target | Before | After |
| --- | --- | --- | --- |
| Standard wins | 48 to 58% | 41.0% (197 of 480) | 50.0% (240 of 480) |
| Standard share of losses in Sector 1 | 45% or less | 11.7% | 13.3% |
| Standard losses by sector 1, 2, 3 | rising | 33, 98, 152 | 32, 68, 140 |
| Veteran wins | 22 to 32% | 22.9% (55 of 240) | 22.9% (55 of 240) |
| Veteran share of losses in Sector 1 | 45% or less | 35.7% | 35.7% |

| Fleet | Standard before | Standard after | Losses S1, S2, S3 before | After | Veteran, both |
| --- | --- | --- | --- | --- | --- |
| Sunward Crusade | 45.0% | 56.3% | 3, 5, 36 | 5, 8, 22 | 17.5% |
| Ashfall Hullbreakers | 30.0% | 36.3% | 8, 23, 25 | 7, 10, 34 | 22.5% |
| Glasswrights | 23.8% | 26.3% | 8, 27, 26 | 5, 29, 25 | 10.0% |
| Eclipse | 47.5% | 65.0% | 5, 13, 24 | 2, 7, 19 | 27.5% |
| Chorus | 42.5% | 52.5% | 5, 15, 26 | 9, 6, 23 | 30.0% |
| Meridian Directorate | 57.5% | 63.8% | 4, 15, 15 | 4, 8, 17 | 30.0% |

- **The gain is real:** 89 paired losses became wins and 46 wins became losses. All 240 Veteran campaigns match `main`
  record for record. Losses here count concessions and timeouts.
- **It sits in the lower half of the band.** The first 240 seeds, used to pick the value, gave 52.1%. The 240 fresh ones gave
  47.9%. Score a tuned value on seeds that did not pick it.
- **0.82 is the next step if Standard still feels hard.** It gave 54.0% (259 of 480), with losses 31, 50, 140. It was not used
  because `economy_ledger_4167_check` needs one of its fixed Standard runs to sell a ship. None does at any value tried
  from 0.79 to 0.85. That check needs a sturdier case first.
- **`RAMP.late.standard` barely moves the win rate.** Cutting it to 1.05 at the same `RAMP.std` gave 49.8% (239 of 480),
  because most Sector 3 losses are to the boss and this number only sizes his escorts. Use the boss tables there.
- **The faction spread is still too wide:** 33.8 points before, 38.8 after on Standard, with Glasswrights and Hullbreakers at
  the bottom. It was not part of this change.

## Faction balance pass (issue 4572, Wave B3, Dec 25 2026)

Issue 4572 lifts the two weakest fleets, closes three rule loopholes, stops a ram from
disarming its own ship and strengthens two big hulls that lost to smaller ones.
Numbers are in `godot/rules/data/tables.json`, rules in `godot/rules/rules.gd`. Every hull keeps its `val` and `FAC_PRICE`,
so ransom, strip, scrap and prize prices stay the same.

**Player only: the shop multiplier, and the hull prices it gives.**

| Fleet | Before | After | Why |
|---|---|---|---|
| Ashfall Hullbreakers | 1.48: 80, 165, 295, 430 | 0.90: 50, 100, 180, 260 | a ram fleet loses ships and could not replace them |
| Glasswrights | 1.20: 110, 205, 350, 410 | 0.95: 85, 160, 275, 325 | same, with the thinnest hulls for their command points |
| Meridian Directorate | 0.84: 60, 130, 210, 310 | 1.00: 70, 155, 250, 370 | main won 16 of 20 on Standard, and their Dominion got stronger |

**Both sides: hulls and guns.**

| Row | Before | After |
|---|---|---|
| Glasswright sliver (`i_wisp`, `i_wisp_l`) | regen 6, no armour | regen 8, armour 5% |
| Glasswright lancet (`i_blade`) | 68 hull, 15 shields, regen 8, no armour | 80 hull, 20 shields, regen 10, armour 5% |
| Glasswright prism (`i_song`, `i_song_w`) | 108 hull, 26 shields (warded 34) | 120 hull, 28 shields (warded 36) |
| Glasswright aperture (`i_carrier`, `i_carrier_a`) | 168 hull, 28 shields (ringing 22) | 184 hull, 30 shields (ringing 24) |
| Eclipse zenith (`d_harvester`, `d_harvester_t`) | 145 hull, repairs 3 | 190 hull, repairs 5 |
| Dominion (`h_dominion`) | 220 hull, 28 shields, regen 12, armour 25% | 280 hull, 34 shields, regen 14, armour 30% |
| Heavy pulse laser (`hturbo`) | 9 a shot, 27 a salvo | 11 a shot, 33 a salvo (the Crusade's heavy battery does 35) |
| Meridian boss (`BOSS_FAC.meridian`) | 0.80 | 0.70, because he carries that laser |

At 0.70 five Sector 3 fleets beat the Meridian boss in 38 of 60 fights, against 37 of 60 on main.

**Enemy fleet budgets.** `RAMP.std` goes from 0.86 to **0.88**, `RAMP.vet` from 1.27 to **1.21** and `RAMP.late.veteran` from
0.88 to **0.89**. Issue 4413 cut `RAMP.std` for every fleet while two of them held the average down. With those two fixed, a
trial at 0.86 gave 60.8%, so a little of the cut goes back. Main had dropped under the Veteran band on other seeds (16 of
120 on seeds 2001 to 2020), so the Veteran budget comes down.

**Rules.**

- **Filed in Armor (Maren)** cuts hull damage by a further 15% in `cmdTaken`, inside the 95% limit. It used to take 15 points
  off every shot, so light guns did nothing at all.
- **A shot that gets a damage bonus for holding still leaves 1 hex of slip at most** (Stationary Volley, Locked Fire Table).
  A ship is only harder to hit after 2 hexes, so it no longer gets both. Without the bonus the slip is unchanged.
- **The Long Focus and Inherited Aim** help your ships only. The Meridian boss gives the same volley Command and got both.
- **A ram never breaks the rammer's own prow.** The recoil stops at 1 prow hit point and the hull still pays all of it. A
  Gutship used to knock out its own rockets with a 2-hex ram. Any ship that rams can now still fire its bow guns that turn.

**Results.** `balance_sim run`, fresh profiles. The control is `8c244e7f3c`, before Waves B1 and B2, so the change also holds
those two waves. "After" is `PAIRSEED=0`, 20 campaigns a cell, the seeds that picked the numbers. The holdout is
`PAIRSEED=1000`, 10 a cell. Losses count concessions.

| Measure | Target | Control | After | Holdout |
| --- | --- | --- | --- | --- |
| Standard wins | 48 to 58% | 54.2% (65 of 120) | 52.5% (63 of 120) | 56.7% (34 of 60) |
| Standard share of losses in Sector 1 | 45% or less | 5.5% | 7.0% | 23.1% |
| Standard losses by sector 1, 2, 3 | rising | 3, 16, 36 | 4, 17, 36 | 6, 6, 14 |
| Standard faction spread | under 25 points | 45 points | 25 points | 50 points |
| Veteran wins | 22 to 32% | 24.2% (29 of 120) | 25.0% (30 of 120) | 31.7% (19 of 60) |
| Veteran share of losses in Sector 1 | 45% or less | 28.6% | 30.0% | 36.6% |
| Veteran losses by sector 1, 2, 3 |  | 26, 51, 14 | 27, 45, 18 | 15, 23, 3 |
| Veteran faction spread |  | 35 points | 15 points | 30 points |

| Fleet | Standard, control | After | Holdout | Veteran, control | After | Holdout |
| --- | --- | --- | --- | --- | --- | --- |
| Sunward Crusade | 65.0% | 40.0% | 60.0% | 10.0% | 20.0% | 40.0% |
| Ashfall Hullbreakers | 30.0% | 50.0% | 30.0% | 35.0% | 25.0% | 40.0% |
| Glasswrights | 35.0% | 50.0% | 50.0% | 5.0% | 25.0% | 50.0% |
| Eclipse | 55.0% | 65.0% | 80.0% | 25.0% | 20.0% | 20.0% |
| Chorus | 65.0% | 60.0% | 60.0% | 30.0% | 35.0% | 20.0% |
| Meridian Directorate | 75.0% | 50.0% | 60.0% | 40.0% | 25.0% | 20.0% |

- **Paired with the control:** on Standard 22 losses became wins and 24 wins became losses. On Veteran it was 16 and 15. The
  averages hold still while the two weak fleets rise, which is the point of the pass.
- **The faction spread is better, not solved.** It is exactly 25 on the scored seeds, so it just misses "under 25". Over all
  180 Standard campaigns it is 27, with Hullbreakers lowest (13 of 30) and Eclipse highest (21 of 30). Six equal fleets at 20
  campaigns each show about 28 by luck alone, so use at least 40 a fleet before moving a price again.
- **Eclipse was already above the band.** On the same 50 Standard seeds main gave 60% and this gives 66%, too close to call.
- **Zenith against flare.** A zenith takes a quarter more damage than flares do for each command point. In equal-point fights
  two zeniths beat four flares 5 times in 32 (1 in 24 on main). A stronger zenith would crowd Totality, whose stats are pinned.
- **Fresh sims pick no tree skills,** so the skill fixes do not show in these rates.
- **What pins the numbers.** `totality_1423_check` rolls Veteran Eclipse fleets: `RAMP.vet` 1.20 leaves an early heavy fleet no
  room for a Totality and its escort, and in Sector 3 `RAMP.vet` times `RAMP.late.veteran` fails at 1.074 and passes at 1.077.
  `weapon_weight_check` keeps `hturbo` at 11 or less, because 12 moves it to a look and sound band with no mix.
  `economy_ledger_4167_check` passes at `RAMP.std` 0.88 to 0.92 and fails from 0.79 to 0.85.
  `desk_wave2_check` pins the Glasswright rules text in `FAC_RULES` at about 190 characters: at 205 the New Campaign desk scrolls.
- **Checks that play a set fight move with the numbers.** Run `tree_effects_test.js`, `map_trial_test`, `shield_pool_test`,
  `round_save_stress` (with its arguments from `godot_checks.txt`) and `battle_stage_3055_check` before the push.
- Check: `godot/rules/test/wave_b3_balance_test.gd`.

## Wave A balance tuning (issue 5411, B2B, Jan 2 2027)

After PR 5292 raised `RAMP.std` to 1.03 and `RAMP.vet` to 1.28 for alternating turns, a 480-campaign baseline
(`PAIRSEED=0` on `e9fdbef842` [`main_e9fdbef8_wavea`] and `PAIRSEED=1000` on `05cc6f53ba` [`main_05cc6f53_p1000`],
`n=40` per faction per difficulty, fresh profiles; zero rules or stat diff from `e9fdbef842` through `05cc6f53ba` and
`41e4dbd3d7`, with only prose/voice copy in PR 5396 and audio/FX in PRs 5402, 5410 and 5414, verified by an 8/8 bit-for-bit
spot-check on `05cc6f53ba`) showed both difficulty means inside R576 bands (Standard 52.9%, Veteran 28.3%), with three
structural outliers:

- **Sunward Crusade split:** Standard sat at 72.5% (20+ points above the other five fleets at 45.0% to 52.5%), driven
  by `SHOP_DISCOUNT.sunward = 0.70` (hulls 50, 90, 140, 200, 240, 365; 7.3 hulls bought per run and 91% conversion in
  Sectors 2 and 3), while Veteran sat lowest at 22.5% with 19 of 40 runs lost in Sector 1 before reaching a shipyard
  (`malek` lost 6 of 10 in Sector 1 Veteran at 6 CP with no cruiser).
- **Eclipse starter deficit (`nekhet`):** Eclipse pooled at 50.0% Standard and 27.5% Veteran, but its zero-cost starter
  admiral `nekhet` was the only Eclipse admiral launching with two ships (6 CP: `d_harvester`, `d_jackal`) and lagged
  at 3/10 Standard and 2/10 Veteran (0/5 on both difficulties on `PAIRSEED=0`) against `anuket` and `khepra` (7 CP,
  4 to 5 ships, 6/10 to 8/10 Standard and 4/10 Veteran).
- **Veteran Sector 1 loss share:** Pooled Veteran Sector 1 losses stood at 45.3% (78 of 172 losses), slightly over the
  45% R576 ceiling.

Table-only levers in `godot/rules/data/tables.json` address these directly while leaving `RAMP`, hull combat stats,
`FAC_PRICE`, `val`, and boss `locked_blast` rules untouched:

| Lever | Before | After | Why |
| --- | --- | --- | --- |
| `SHOP_DISCOUNT.sunward` and Sunward `HULLS.cost` | 0.70: hulls 50, 90, 140, 200, 240, 365 | 0.90: hulls 65, 115, 180, 255, 305, 470 (variants synced) | ends the 30% shipyard discount fueling Sunward's S2/S3 Standard snowball; aligns with Hullbreakers (0.90) |
| `ADMIRALS.malek.start` | `["harrow","harrow","warden","warden"]` (6 CP) | `["harrow","harrow","harrow","warden"]` (7 CP) | replaces one Warden with a Harrow to cut Sunward's Sector 1 Veteran attrition (6/10 to 3/10 S1 losses) |
| `ADMIRALS.malek.alt` | `["vs_harrow_t","vs_harrow_t","harrow"]` (6 CP) | `["vs_harrow_t","vs_harrow_t","harrow","warden"]` (7 CP) | keeps Malek's Mastery I alternate fleet at 7 CP parity with `malek.start` (`burn7_q3_sunward_alt_test.gd`) |
| `ADMIRALS.nekhet.start` | `["d_harvester","d_jackal"]` (6 CP, 2 ships) | `["d_harvester","d_jackal","d_scythe"]` (7 CP, 3 ships) | matches `anuket`/`khepra` 7 CP launch parity and gives Nekhet's `lineGuard` doctrine a third hull |

**Paired results (`balance_sim.gd -- run 20`, fresh profiles, 480 paired campaigns).** Verified via
`node godot/rules/sim/compare_trials.js` on both `PAIRSEED=0` (`n=240`, control `main_e9fdbef8_wavea` on `e9fdbef842`)
and `PAIRSEED=1000` (`n=240`, control `main_05cc6f53_p1000` on `05cc6f53ba`). All 320 runs for the four unchanged
factions (`meridian`, `hullbreakers`, `chorus`, `glasswrights`) match control bit for bit. Zero crashes, zero
concessions, zero run timeouts, zero battle timeouts.

| Measure | R576 target | Control P0 / P1000 / Pooled | Tuned P0 / P1000 / Pooled |
| --- | --- | --- | --- |
| Standard wins | 48 to 58% | 52.5% / 53.3% / 52.9% (127/240) | 50.0% / 53.3% / 51.7% (124/240) |
| Standard faction spread | under 22.5 pp | 40.0 / 20.0 / 27.5 pp | 15.0 / 20.0 / 15.0 pp |
| Standard S1 share of losses | 45% or less | 12.3% / 25.0% / 18.6% | 10.0% / 23.2% / 16.4% |
| Standard losses S1 / S2 / S3 (pooled) | rising | 21 / 57 / 35 | 19 / 56 / 41 |
| Veteran wins | 22 to 32% | 27.5% / 29.2% / 28.3% (68/240) | 30.8% / 30.0% / 30.4% (73/240) |
| Veteran faction spread | under 22.5 pp | 30.0 / 20.0 / 12.5 pp | 25.0* / 15.0 / 7.5 pp |
| Veteran S1 share of losses | 45% or less | 35.6% / 55.3% / 45.3% | 33.7% / 52.4%* / 43.1% |
| Veteran losses S1 / S2 / S3 (pooled) | forward curve | 78 / 72 / 22 | 72 / 73 / 22 |

| Fleet (`n=40` pooled; P0 / P1000) | Standard control | Standard tuned | Delta | Veteran control | Veteran tuned | Delta |
| --- | --- | --- | --- | --- | --- | --- |
| Sunward Crusade | 72.5% (80 / 65) | 55.0% (45 / 65) | -17.5 pp | 22.5% (20 / 25) | 30.0% (25 / 35) | +7.5 pp |
| Eclipse | 50.0% (40 / 60) | 60.0% (60 / 60) | +10.0 pp | 27.5% (15 / 40) | 32.5% (30 / 35) | +5.0 pp |
| Ashfall Hullbreakers | 52.5% (55 / 50) | 52.5% (55 / 50) | 0.0 pp | 27.5% (35 / 20) | 27.5% (35 / 20) | 0.0 pp |
| Meridian Directorate | 50.0% (50 / 50) | 50.0% (50 / 50) | 0.0 pp | 30.0% (30 / 30) | 30.0% (30 / 30) | 0.0 pp |
| Chorus | 47.5% (45 / 50) | 47.5% (45 / 50) | 0.0 pp | 27.5% (20 / 35) | 27.5% (20 / 35) | 0.0 pp |
| Glasswrights | 45.0% (45 / 45) | 45.0% (45 / 45) | 0.0 pp | 35.0% (45 / 25) | 35.0% (45 / 25) | 0.0 pp |

- **Pooled `n=40` vs single-split (`n=20`) artifacts (`*` above):** Every R576 band passes cleanly on the pooled
  480-campaign grid (`15.0 pp` Standard spread, `7.5 pp` Veteran spread, `43.1%` Veteran S1 loss share). Two single-split
  `n=20` rows sit above target purely from untouched-faction seed draws: on `PAIRSEED=0` Veteran, the `25.0 pp` spread
  is spanned strictly by untouched Glasswrights (45%) minus untouched Chorus (20%), which reverses to `-10.0 pp` on
  `PAIRSEED=1000` (25% vs 35%) and pools to `7.5 pp`; on `PAIRSEED=1000` Veteran, the four untouched factions alone
  produce 28 of 58 losses in Sector 1 (`48.3%`, vs 16 of 54 = `29.6%` on `PAIRSEED=0`), so forcing `PAIRSEED=1000`
  alone under 45% would overfit to seed 1000 or push pooled Veteran over 32%.
- **Sunward per-admiral check (`n=10` per difficulty) and 0.85 sensitivity:** Under `0.90` + `malek` 7 CP, `vex` moved
  `7/10 -> 4/10` Standard and `2/10 -> 1/10` Veteran, `malek` moved `6/10 -> 4/10` Standard and held `2/10 -> 2/10`
  Veteran (cutting S1 Veteran losses `6 -> 3`), `ashgrove` moved `7/10 -> 6/10` Standard and `2/10 -> 5/10` Veteran, and
  `thale` moved `9/10 -> 8/10` Standard and `3/10 -> 4/10` Veteran. A separate 80-run probe at
  `SHOP_DISCOUNT.sunward = 0.85` kept Standard too hot (65.0% pooled; 75.0% on `PAIRSEED=1000`, pushing `PAIRSEED=1000`
  spread to 30.0 pp) while giving weaker Veteran lift (27.5% pooled), confirming `0.90` is the cleaner optimum.
- **Paired flips (pooled `n=480`):** Standard had 9 losses become wins and 12 wins become losses (Sunward +4/-11,
  Eclipse +5/-1); Veteran had 9 losses become wins and 4 wins become losses (Sunward +6/-3, Eclipse +3/-1).
- **`locked_blast` unchanged (`n=480`):** control 144 locks, 127 fired, 59.1% hit / 40.9% dodged, 97.8% exit available,
  91.0% escaped, mean first shot round 2.03; tuned 146 locks, 130 fired, 58.5% hit / 41.5% dodged, 98.5% exit available,
  92.6% escaped, mean first shot round 2.03 (0 invalid aim, escort, wing, or battle-end cancels in both arms).
- **Rules parity untouched:** all 373 saved rules parity battles pass with 0 changes; 11 of 30 saved seeded campaign runs
  moved purely from Sunward hull prices, Malek's starting Harrow, and Nekhet's starting Mote (`hunter.txt.br` identical).

## Modern roguelite curve (R576, Dec 12 2026)

Ryan's Dec 12 pick (R576, issue 3748) supersedes the Nov 24 flat difficulty-target assumptions below in favor of modern
roguelite pacing across the three sectors:

- **Forward-escalating sector curve:** Sector 1 stays forgiving so runs build momentum instead of dying in early Sector 1
  fights (in the baseline 480-campaign sim on `150ec728`, 59% of Standard losses [45/76] and 70% of Veteran losses
  [111/158] happened in Sector 1), while Sectors 2 and 3 ramp steadily into a climactic Sector 3 boss fight (replacing
  the reverse-funnel `RAMP.thin` and low Sector 3 `BOSS_SCALE` / `BOSS_DMG` curve).
- **Outlier and parity cleanup:** bring down Eclipse / `khepra` dominance, lift Glasswrights (`i_wisp`, Sector 1 boss,
  `mirelle`) and under-CP Sector 1 admirals (`mending`, `thale`, `kassar`, `maren`, `mott`), and sync stale
  `campaign_tables.json` torpedo `evMult` to `1.5` (matching `tables.json` and R560).

**Target bands (issue 3748) and where PR 3758 landed (merged `59d1c5f7`, Dec 13 2026).** Fresh zero-meta profile,
`balance_sim.gd`. Judge a balance change against these bands, not against the Nov 24 table below.

| Measure | Target band | PR 3758 sample (PAIRSEED 0) | Pooled with Board's PAIRSEED 1000 set |
| --- | --- | --- | --- |
| Standard overall win rate | 48 to 58% | 56.7% | 48.8% |
| Veteran overall win rate | 22 to 32% | 30.0% | 29.2% |
| Share of losses in Sector 1 | 45% or less | about 30% | about 30% |
| Sector 3 boss carry win rate (Veteran) | 65 to 85% | 68.3% | not rerun |
| Winning fleets' hull left after the boss | about 40 to 60% | 71.9% (not met) | not rerun |
| Faction spread (best minus worst) | under 22.5 percentage points (old Standard range 62.5 to 85%) | 25 percentage points | 15 Standard, 12.5 Veteran |

- The `d_jackal` hull cut from 100 to 82 is intentional (issue 3748 named 82 to 86), replacing the value #3665 kept.
- n=20 per faction cell is 5 percentage points per campaign; under about 20 percentage points nothing is a result without a mechanism
  (Muse #3760). Report rates with and without concessions and timeouts, and split Sector 3 deaths into pre-boss and boss.
- The boss-hull gap and the measurement fixes are post-playtest work in #3765; no boss number changes before the playtest.

## Full-run faction balance (Nov 24 2026 historical baseline, superseded by R576)

Ryan's Nov 24 pick (issue 1992) gives all six factions the same full-run win-rate target at each difficulty.
On 240 seeds per faction, aim for every faction within 3 percentage points of its difficulty's six-faction mean.
Keep the means within 3 points of the reference means of 40.8% on Veteran and 70.8% on Standard.

The issue 1379 torpedo merge (Nov 20) raised Veteran full-run win rates by 13 to 15 points for four of the six factions.
No sim measured it at the time, because the Monte Carlo bot was broken from that merge until PR 1638. Ryan picked option C
from `/mnt/project-files/sim_recheck_1632/rebalance_options.md` (tables on issues 1298, 1354 and 1484). Option C sets two
levers, in the canonical Godot table file (`godot/rules/data/tables.json`; `godot/campaign/data/campaign_tables.json` holds only the 16 campaign-only overlay tables since issue 4099). Protocol effects come from `godot/rules/derive.gd:boon_fx()`, kept in sync with `BOON_FX` in `godot/campaign/data/campaign_tables.json` by `godot/rules/test/derive_parity_4084_test.gd`:

- **Difficulty, every faction at once.** `RAMP.vet` 1.1 to 1.15 and `RAMP.std` 0.9 to 0.95 (enemy fleet budget per AI level).
  Each 0.1 moved every faction's full-run win rate by about 11 points.
- **One faction, player only.** R414 set `SHOP_DISCOUNT` to Hegemony 0.7, Crusade 1.1, Hullbreakers 1.15, Chorus 0.75,
  Glasswrights 1.2, Eclipse 1.4. The shipyard's baked `h.cost` is `h.val` times this multiplier, rounded to the nearest 5.
  Captured hulls sold at the Crusade's shipyard also use its multiplier (issue 1384). Ransom, strip and scrap use the ladder
  value. Enemy fleets use combat stats. Recalculate each affected hull's `cost` in `tables.json` and reseal with `reseal_tables.gd`.

The reference means came from 240 seeds per faction and difficulty on `bf9b9652d`. Both measurements below use Godot
4.7.2 `run` mode, seeds 1 through 240 per cell, on `256071fee` with the Chorus refit fix from issue 1992. The baseline
uses R414 prices. The tuned rows use the selected price for each faction, with 2,880 pairs of baseline and tuned campaigns.
The combined tables reproduced all 24 campaigns on seeds 1 and 2 across both difficulties and all six factions.

| Level | Price set | Crusade | Hegemony | Hullbreakers | Chorus | Glasswrights | Eclipse | Mean |
|---|---|---|---|---|---|---|---|---|
| Veteran | Baseline | 31.7% | 47.1% | 49.2% | 45.4% | 40.8% | 29.2% | 40.6% |
| Veteran | Tuned | 43.8% | 40.0% | 41.7% | 45.0% | 40.8% | 40.8% | 42.0% |
| Standard | Baseline | 62.9% | 73.3% | 77.9% | 73.8% | 69.6% | 66.3% | 70.6% |
| Standard | Tuned | 71.7% | 71.7% | 69.6% | 72.5% | 69.6% | 74.6% | 71.6% |

The widest faction gap from its own difficulty mean is 2.99 percentage points on each level, calculated from the win
counts. The tuned shipyard multipliers are 0.70 for Crusade, 0.84 for Hegemony, 1.48 for Hullbreakers, 0.98 for Chorus,
1.20 for Glasswrights, and 1.10 for Eclipse. Issue 4076 later set Chorus to 1.40 and Eclipse to 0.80. Issue 4572 set
Hullbreakers to 0.90, Glasswrights to 0.95 and Meridian to 1.00.

To split a 240-seed measurement into batches, run the command below for each faction and difficulty with `PAIRSEED`
offsets 0, 20, 40 through 220. Together the batches cover seeds 1 through 240 and 2,880 full campaigns.

```bat
set "PFACTION=voidsworn"
set "AI=standard"
set "PAIRSEED=0"
set "SIM_ARM=current"
tools\pc\balance_sim.bat run 20 nopause
```

To reproduce the grid in one process, leave `PFACTION` and `AI` unset and run the same 240 seeds per cell.

```bat
set "PFACTION="
set "AI="
set "PAIRSEED=0"
tools\pc\balance_sim.bat run 240 nopause
```

Each cell plays 240 complete campaigns with its own faction's admirals and fleet, including repairs and spending
through the shipyard. Use `campaign` for battle-level checks of `RAMP` and `run` for full-campaign checks of
`RAMP` and shop prices.

## Ability spread (R63, issue 1510)

Every active combat ability that defines a faction's battle tempo sits on at least two non-variant, non-squadron hulls
globally and within each faction that carries it, while `reclaim` (Repair swarm) remains signature to Eclipse capital
hulls (`d_harvester` and `d_totality`). Three former single-hull abilities were spread in `tables.json` and
`campaign_tables.json` (clearing `ROS-9`):

- **`focus` (Concentrated fire): `penitent` and `cathedral` (Sunward Crusade).** The Bastion-class battleship moves
  from `surge` to `focus` so Sunward broadside and lance gunships share a focused-fire line-of-battle identity.
  `surge` stays on two Glasswright shield-first hulls (`i_song` and `i_boss`).
- **`ionpulse` (Ion pulse): `h_interdictor` and `h_dominion` (Meridian Directorate).** The Dominion dreadnought moves
  from single-wing `launch` (dropping its token 1-bay hangar, keeping `h_vanguard` as Directorate's carrier hull) to
  `ionpulse`, giving Directorate line fleets an anchor shield-stripper alongside the Cordon destroyer.
- **`frenzy` (Blood frenzy): `b_drone` and `b_razor` (the Chorus).** The Chorus bud-drone frigate moves from `regrow`
  to `frenzy` to match its close-range Acid thorns and Spine volley loadout, while the ranged Chorus spitter destroyer
  keeps `regrow` (`b_spitter`) and Chorus players see Blood frenzy from Battle 1.
