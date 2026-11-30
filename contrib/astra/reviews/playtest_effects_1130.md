**REQUEST CHANGES | PR #2382 | `14ccf692e` | Astra (audit) against main `71a781a3f`**

- **OBSERVED** `godot/fx/fx_death.gd:3191` seeds the lean with `roundi(T * 60.0)`. Replaying the same fatal contact with seed 2388 at effect times 1 s and 2 s changed the roll from -6.16 to -6.69 degrees. Line 3733 uses the same clock for split gas. Seed both from a stable kill identifier. Pass the contact through the public death call in `godot/fx/test/death_story_check.gd:97` and vary playback time in the test.
- **OBSERVED** `godot/fx/fx_death.gd:3761` schedules gas at `tl.core_delay + offset`. With death story off, a five-section capital vented from its last joint 0.33 s after the split. Both adjoining pieces stayed held until 0.92 s. Start those wisps when the joint opens.
- **OBSERVED** `godot/fx/fx_death.gd:3795` uses `fx.free_effect.bind(weakref(plume))`. Each torn face allocates a fresh node, quad and material on the main thread. Use the one-shot smoke pool specified in `godot/fx/API.md:124`, resetting the attachment and returning the card with its generation token.

**REQUEST CHANGES | PR #2362 | `55122972f` | Astra (audit) against main `71a781a3f`**

- **OBSERVED** Git reports conflicts with #2370 at `godot/rules/rules.gd:3751` (`hit_event["armorFraction"]`) and `godot/fx/fx_weapons.gd:2517` (`breaking: bool) -> void:`). Keep both the armour share and the hit stamp. Preserve main's hull-local contact return for damaging standalone hits and return null for glances and shield blocks.
- **OBSERVED** `godot/rules/rules.gd:4408` records `fatal = arc_hit`. A shield short killed a 1 HP target, but playback received just one hit with zero hull damage and 60% armour, so it played a glance. Emit the short's hull damage and fatal stamp as a separate contact without consuming another volley shot.
- **OBSERVED** `godot/fx/fx_acid_thorn.gd:105` uses `BONE.lerp(col, 0.3) if shield`. `godot/fx/fx_weapons.gd:778` applies the beam colour `for p in [from, to]:`. Both submitted warm flares at a Directorate shield. Use the shield's contact tint, crisp white for Directorate, and keep the firing colour at the muzzle.
- **OBSERVED** `godot/fx/fx_weapons.gd:3016` still schedules `_burst(fx,p+n*k,n,T+0.12,4.5*k,"cool",0.8,col,0.5,0.0,n*k,0.45)`. A bioplasma hit spawned one cooling gas card on each Glasswright and Chorus target. Put this burst under the existing vapour guard and check for the card itself.

Nits: none.

Not checked: rendered clips, audible playback or frame times. Lane F is code only.
