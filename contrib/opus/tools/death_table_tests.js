'use strict';
// Issue 2412: fixture tests for the death picker table validator (contrib/opus/tools/death_table_check.js).
// The real table must pass; each broken copy must fail with its own id.
const T = require('./death_table_check.js');
const ctx = T.loadContext();
const base = T.loadTable();
const copy = () => JSON.parse(JSON.stringify(base));
let pass = 0, fail = 0;
function check(name, fn) {
  try { if (fn() === false) throw new Error('returned false'); pass++; console.log('PASS ' + name); }
  catch (e) { fail++; console.log('FAIL ' + name + ': ' + (e && e.message)); }
}
const failsWith = (t, id) => { const e = T.validate(t, ctx); if (!e.some(x => x.id === id)) throw new Error('wanted ' + id + ', got ' + JSON.stringify(e.slice(0, 3))); return true; };

check('real_table_passes', () => { const e = T.validate(base, ctx); if (e.length) throw new Error(e.map(x => x.msg).join('; ')); });
check('every_rules_weapon_has_a_row', () => Object.keys(ctx.W).every(id => id in base.weapons));
check('every_faction_has_a_row', () => Object.keys(ctx.FACTIONS).every(f => f in base.factions));
check('every_rules_cause_has_a_row', () => Object.keys(ctx.KILL_CAUSES).every(c => c in base.causes));
check('missing_weapon_fails', () => { const t = copy(); delete t.weapons.gauss; return failsWith(t, 'weapon_missing'); });
check('unknown_weapon_fails', () => { const t = copy(); t.weapons.plasma_cannon = { kind: 'battery', cause: 'blast' }; return failsWith(t, 'weapon_unknown'); });
check('weapon_cause_against_rules_fails', () => { const t = copy(); t.weapons.torp.cause = 'blast'; return failsWith(t, 'weapon_cause'); });
check('unknown_cause_fails', () => { const t = copy(); t.weapons.lance.cause = 'vaporise'; return failsWith(t, 'cause_unknown'); });
check('extra_cause_row_fails', () => { const t = copy(); t.causes.vaporise = JSON.parse(JSON.stringify(t.causes.blast)); return failsWith(t, 'cause_unknown'); });
check('missing_faction_fails', () => { const t = copy(); delete t.factions.ithar; return failsWith(t, 'faction_missing'); });
check('eclipse_not_violet_fails', () => { const t = copy(); t.factions.deathless.cause_overrides.cut = { colours: [[0.4, 1.0, 0.5]] }; return failsWith(t, 'never_breach'); });
check('eclipse_violet_literal_passes', () => { const t = copy(); t.factions.deathless.cause_overrides.cut = { colours: [[0.6, 0.3, 1.0]] }; return T.validate(t, ctx).length === 0; });
check('sunward_blue_fails', () => { const t = copy(); t.factions.voidsworn.cause_overrides.cut = { colours: [[0.3, 0.5, 1.0]] }; return failsWith(t, 'never_breach'); });
check('glasswright_fire_tag_fails', () => { const t = copy(); t.causes.big.tags.push('fire'); return failsWith(t, 'never_breach'); });
check('melt_smoke_fails_r398', () => { const t = copy(); t.causes.melt.tags.push('smoke'); return failsWith(t, 'never_breach'); });
check('chorus_unswapped_shrapnel_fails', () => { const t = copy(); delete t.factions.chorus.swap.shrapnel; return failsWith(t, 'never_breach'); });
check('combat_field_fails', () => { const t = copy(); t.causes.big.dmg = 12; return failsWith(t, 'combat_field'); });
check('combat_field_nested_fails', () => { const t = copy(); t.weapons.torp.salvage = 1; return failsWith(t, 'combat_field'); });
check('more_than_three_pieces_fails', () => { const t = copy(); t.sizes.flagship.main_pieces_max = 4; return failsWith(t, 'pieces_over_three'); });
check('unmapped_hull_class_fails', () => { const t = copy(); delete t.class_size.Ark; return failsWith(t, 'class_unmapped'); });
check('break_style_matches_faction_looks', () => { const t = copy(); t.factions.hegemony.break_style = 'peel'; return failsWith(t, 'break_style'); });
check('resolve_rules_cause_is_outer_key', () => T.resolve(base, ctx, { weapon: 'battery', cls: 'Cruiser', faction: 'corsair', cause: 'dark' }).cause === 'dark');
check('resolve_ion_is_cold', () => { const r = T.resolve(base, ctx, { weapon: 'ion', cls: 'Cruiser', faction: 'voidsworn' }); return r.face === 'cold_scar_lights_first' && !r.tags.includes('melted_flaps'); });
check('resolve_directorate_cut_cold_edge', () => { const r = T.resolve(base, ctx, { weapon: 'lance', cls: 'Cruiser', faction: 'hegemony' }); return r.face === 'cold_blue_white_edge' && !r.tags.includes('hot_glow'); });
check('resolve_chorus_melt_keeps_rupture', () => T.resolve(base, ctx, { weapon: 'tendril', cls: 'Cruiser', faction: 'chorus' }).where === 'chorus_own_rupture');
check('resolve_small_hull_archetype', () => T.resolve(base, ctx, { weapon: 'torp', cls: 'Frigate', faction: 'voidsworn' }).small === 'snap');
check('resolve_no_weapon_uses_cause_row', () => T.resolve(base, ctx, { weapon: '', cls: 'Cruiser', faction: 'ithar', cause: 'tidal' }).where === 'nearest_well_line');
check('resolve_is_stable', () => JSON.stringify(T.resolve(base, ctx, { weapon: 'gauss', cls: 'Carrier', faction: 'deathless' })) === JSON.stringify(T.resolve(base, ctx, { weapon: 'gauss', cls: 'Carrier', faction: 'deathless' })));
const CREW = [{ id: 'c1', kind: 'crew', opening: false }];
check('pods_only_on_human_factions', () => ['chorus', 'ithar', 'deathless'].every(f => !T.resolve(base, ctx, { weapon: 'torp', cls: 'Battleship', faction: f, rooms: CREW }).extras.includes('escape_pods'))
  && T.resolve(base, ctx, { weapon: 'torp', cls: 'Battleship', faction: 'corsair', rooms: CREW }).extras.includes('escape_pods'));

// Room-gated looks (Artoo on PR 2416 @ cba81c63): a reactor burst, cook-offs and spine chains need a real source room.
const pick = (o) => T.resolve(base, ctx, Object.assign({ weapon: 'battery', cls: 'Cruiser', faction: 'corsair' }, o));
const GATED = ['reactor', 'secondary_blasts', 'chain_blasts_down_spine', 'pieces_still_dying', 'escape_pods'];
check('no_room_data_keeps_gated_looks_as_candidates', () => { const r = pick({});
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && !r.tags.includes('cook_off') && !r.tags.includes('chain_blasts')
    && r.cook_off_sources.length === 0 && GATED.every(k => r.candidates.includes(k)); });
check('known_empty_rooms_apply_nothing_gated', () => { const r = pick({ rooms: [] });
  return r.overlays.length === 0 && r.candidates.length === 0 && !r.tags.includes('cook_off') && GATED.every(k => !r.extras.includes(k)); });
check('one_magazine_one_cook_off_no_reactor_burst', () => { const r = pick({ rooms: [{ id: 'm1', kind: 'magazine', opening: false }] });
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && r.tags.includes('cook_off') && JSON.stringify(r.cook_off_sources) === '["m1"]'; });
check('reactor_off_the_opening_piece_is_no_burst', () => { const r = pick({ rooms: [{ id: 'r1', kind: 'reactor', opening: false }] });
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && JSON.stringify(r.cook_off_sources) === '["r1"]'; });
check('reactor_in_opening_piece_bursts_once_per_source', () => { const r = pick({ rooms: [{ id: 'r1', kind: 'reactor', opening: true }, { id: 'r1', kind: 'reactor', opening: true }, { id: 'm2', kind: 'magazine', opening: false }] });
  return JSON.stringify(r.overlays) === '["reactor"]' && r.tags.includes('big_flash') && JSON.stringify(r.cook_off_sources) === '["m2","r1"]'; });
check('big_kill_without_rooms_has_no_cook_off', () => !pick({ weapon: 'torp', rooms: [] }).tags.includes('cook_off'));
check('melt_cook_off_needs_a_source', () => !pick({ weapon: 'tendril', faction: 'voidsworn', rooms: [] }).tags.includes('cook_off')
  && pick({ weapon: 'tendril', faction: 'voidsworn', rooms: [{ id: 'm1', kind: 'magazine' }] }).tags.includes('cook_off'));
check('ion_final_tags_stay_cold', () => ['voidsworn', 'corsair', 'deathless'].every(f => [undefined, [], [{ id: 'r1', kind: 'reactor', opening: true }]].every(rooms => {
  const r = T.resolve(base, ctx, { weapon: 'ion', cls: 'Cruiser', faction: f, rooms });
  return r.face === 'cold_scar_lights_first' && !r.tags.includes('hot_glow') && !r.tags.includes('melted_flaps') && r.tags.includes('lights_die') && !r.extras.includes('edge_cooling') && !r.candidates.includes('edge_cooling'); })));
check('lance_keeps_edge_cooling', () => { const r = T.resolve(base, ctx, { weapon: 'lance', cls: 'Cruiser', faction: 'voidsworn', rooms: [] }); return r.tags.includes('hot_glow') && r.extras.includes('edge_cooling'); });
check('unknown_room_kind_fails', () => { const t = copy(); t.overlays.reactor.needs_rooms = ['warp_core']; return failsWith(t, 'room_unknown'); });
check('gated_never_breach_is_caught', () => { const t = copy(); t.extras.secondary_blasts.tags.push('fire'); return failsWith(t, 'never_breach'); });

console.log(pass + fail + ' tests, ' + pass + ' pass, ' + fail + ' fail');
process.exit(fail ? 1 : 0);
