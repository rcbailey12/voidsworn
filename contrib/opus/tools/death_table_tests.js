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
check('missing_faction_fails', () => { const t = copy(); delete t.factions.glasswrights; return failsWith(t, 'faction_missing'); });
check('eclipse_not_violet_fails', () => { const t = copy(); t.factions.eclipse.cause_overrides.cut = { colours: [[0.4, 1.0, 0.5]] }; return failsWith(t, 'never_breach'); });
check('eclipse_violet_literal_passes', () => { const t = copy(); t.factions.eclipse.cause_overrides.cut = { colours: [[0.6, 0.3, 1.0]] }; return T.validate(t, ctx).length === 0; });
check('sunward_blue_fails', () => { const t = copy(); t.factions.sunward.cause_overrides.cut = { colours: [[0.3, 0.5, 1.0]] }; return failsWith(t, 'never_breach'); });
check('glasswright_fire_tag_fails', () => { const t = copy(); t.causes.big.tags.push('fire'); return failsWith(t, 'never_breach'); });
check('melt_smoke_fails_r398', () => { const t = copy(); t.causes.melt.tags.push('smoke'); return failsWith(t, 'never_breach'); });
check('chorus_unswapped_shrapnel_fails', () => { const t = copy(); delete t.factions.chorus.swap.shrapnel; return failsWith(t, 'never_breach'); });
check('combat_field_fails', () => { const t = copy(); t.causes.big.dmg = 12; return failsWith(t, 'combat_field'); });
check('combat_field_nested_fails', () => { const t = copy(); t.weapons.torp.salvage = 1; return failsWith(t, 'combat_field'); });
check('more_than_three_pieces_fails', () => { const t = copy(); t.sizes.flagship.main_pieces_max = 4; return failsWith(t, 'pieces_over_three'); });
check('unmapped_hull_class_fails', () => { const t = copy(); delete t.class_size.Ark; return failsWith(t, 'class_unmapped'); });
check('break_style_matches_faction_looks', () => { const t = copy(); t.factions.meridian.break_style = 'peel'; return failsWith(t, 'break_style'); });
check('resolve_rules_cause_is_outer_key', () => T.resolve(base, ctx, { weapon: 'battery', cls: 'Cruiser', faction: 'hullbreakers', cause: 'dark' }).cause === 'dark');
check('resolve_ion_is_cold', () => { const r = T.resolve(base, ctx, { weapon: 'ion', cls: 'Cruiser', faction: 'sunward' }); return r.face === 'cold_scar_lights_first' && !r.tags.includes('melted_flaps'); });
check('resolve_directorate_cut_cold_edge', () => { const r = T.resolve(base, ctx, { weapon: 'lance', cls: 'Cruiser', faction: 'meridian' }); return r.face === 'cold_blue_white_edge' && !r.tags.includes('hot_glow'); });
check('resolve_chorus_melt_keeps_rupture', () => T.resolve(base, ctx, { weapon: 'tendril', cls: 'Cruiser', faction: 'chorus' }).where === 'chorus_own_rupture');
check('big_death_core_uses_the_shared_damage_glow', () => Object.keys(base.factions).filter(f => f !== 'chorus').every(faction => {
  const { colours } = T.resolve(base, ctx, { weapon: 'torp', cls: 'Cruiser', faction });
  return colours.some(({ key, rgb }) => key === 'damage_glow' && rgb === ctx.looks[faction].damage_glow)
    && colours.every(({ key }) => key !== 'fire' && key !== 'fire_mid');
}));
check('chorus_causes_take_the_three_organic_colours', () => {
  const slots = { rim: 'tissue', spark: 'chitin', light: 'chitin', damage_glow: 'ichor' };
  return Object.keys(base.causes).every(cause => T.resolve(base, ctx, { cause, cls: 'Cruiser', faction: 'chorus' })
    .colours.every(({ key, rgb }) => slots[key] && rgb === ctx.looks.chorus.interior.roles[slots[key]]));
});
check('resolve_small_hull_archetype', () => T.resolve(base, ctx, { weapon: 'torp', cls: 'Frigate', faction: 'sunward' }).small === 'snap');
check('resolve_no_weapon_uses_cause_row', () => T.resolve(base, ctx, { weapon: '', cls: 'Cruiser', faction: 'glasswrights', cause: 'tidal' }).where === 'nearest_well_line');
check('resolve_is_stable', () => JSON.stringify(T.resolve(base, ctx, { weapon: 'gauss', cls: 'Carrier', faction: 'eclipse' })) === JSON.stringify(T.resolve(base, ctx, { weapon: 'gauss', cls: 'Carrier', faction: 'eclipse' })));
const CREW = [{ id: 'c1', kind: 'crew', opening: false }];
check('pods_only_on_human_factions', () => ['chorus', 'glasswrights', 'eclipse'].every(f => !T.resolve(base, ctx, { weapon: 'torp', cls: 'Battleship', faction: f, rooms: CREW }).extras.includes('escape_pods'))
  && T.resolve(base, ctx, { weapon: 'torp', cls: 'Battleship', faction: 'hullbreakers', rooms: CREW }).extras.includes('escape_pods'));

// Room-gated looks (Artoo on PR 2416 @ cba81c63): a reactor burst, cook-offs and spine chains need a real source room.
const pick = (o) => T.resolve(base, ctx, Object.assign({ weapon: 'battery', cls: 'Cruiser', faction: 'hullbreakers' }, o));
const GATED = ['reactor', 'secondary_blasts', 'chain_blasts_down_spine', 'pieces_still_dying', 'escape_pods'];
check('no_room_data_keeps_gated_looks_as_candidates', () => { const r = pick({});
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && !r.tags.includes('cook_off') && !r.tags.includes('chain_blasts')
    && r.blasts.length === 0 && GATED.every(k => r.candidates.includes(k)); });
check('known_empty_rooms_apply_nothing_gated', () => { const r = pick({ rooms: [] });
  return r.overlays.length === 0 && r.candidates.length === 0 && !r.tags.includes('cook_off') && GATED.every(k => !r.extras.includes(k)); });
check('one_magazine_off_the_break_one_later_cook_off', () => { const r = pick({ rooms: [{ id: 'm1', kind: 'magazine', opening: false }] });
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && !r.tags.includes('chain_blasts') && r.tags.includes('cook_off')
    && !r.extras.includes('chain_blasts_down_spine') && JSON.stringify(r.blasts) === '[{"id":"m1","kind":"magazine","beat":"secondary_blasts"}]'; });
check('core_off_the_opening_piece_is_no_burst', () => { const r = pick({ rooms: [{ id: 'r1', kind: 'core', opening: false }] });
  return r.overlays.length === 0 && !r.tags.includes('big_flash') && JSON.stringify(r.blasts.map(x => x.beat)) === '["secondary_blasts"]'; });
// Artoo follow-up @ 1d7a1ee8: a source that could feed the reactor burst, the pre-break chain and the later cook-off fires once.
check('one_blast_per_source_across_all_beats', () => { const r = pick({ rooms: [
    { id: 'r1', kind: 'core', opening: true }, { id: 'r1', kind: 'core', opening: true },
    { id: 'm1', kind: 'magazine', opening: true }, { id: 'm2', kind: 'magazine', opening: false }] });
  const ids = r.blasts.map(x => x.id);
  return ids.length === new Set(ids).size && JSON.stringify(r.blasts) === JSON.stringify([
    { id: 'm1', kind: 'magazine', beat: 'chain_blasts_down_spine' }, { id: 'm2', kind: 'magazine', beat: 'secondary_blasts' },
    { id: 'r1', kind: 'core', beat: 'reactor' }])
    && JSON.stringify(r.overlays) === '["reactor"]' && ['big_flash', 'chain_blasts', 'cook_off'].every(t => r.tags.includes(t)); });
check('lone_opening_core_is_the_burst_only', () => { const r = pick({ rooms: [{ id: 'r1', kind: 'core', opening: true }] });
  return r.blasts.length === 1 && r.blasts[0].beat === 'reactor' && !r.extras.includes('chain_blasts_down_spine') && !r.extras.includes('secondary_blasts') && !r.tags.includes('cook_off'); });
// Rooms exactly as tools/recipe/destruct_v2.py writes them (PR 2407 @ 5a6ea24b: name, kind, role, lo, hi, segment, spans),
// through the adapter. ecore maps to core and bridge to crew in the exporter; opening = owner segment in the opened piece.
const EXPORTED = [
  { name: 'in_core_aft', kind: 'ecore', role: 'core', lo: [-0.3, -0.05, -0.08], hi: [-0.1, 0.05, 0.08], segment: 2, spans: [1, 2] },
  { name: 'in_mag_port', kind: 'magazine', role: 'magazine', lo: [0.1, -0.04, -0.1], hi: [0.2, 0.04, -0.02], segment: 1, spans: [1] },
  { name: 'in_mag_stbd', kind: 'magazine', role: 'magazine', lo: [0.1, -0.04, 0.02], hi: [0.2, 0.04, 0.1], segment: 0, spans: [0] },
  { name: 'in_bridge', kind: 'bridge', role: 'crew', lo: [0.3, 0.02, -0.03], hi: [0.36, 0.06, 0.03], segment: 0, spans: [0] },
  { name: 'in_store', kind: 'store', role: 'other', lo: [0, -0.02, -0.02], hi: [0.04, 0.02, 0.02], segment: 1, spans: [1] }];
check('exporter_records_through_the_adapter', () => {
  const rooms = T.roomsFromExport(EXPORTED, [2]);
  if (JSON.stringify(rooms.map(r => [r.id, r.kind, r.opening])) !== JSON.stringify([['in_core_aft', 'core', true], ['in_mag_port', 'magazine', false],
    ['in_mag_stbd', 'magazine', false], ['in_bridge', 'crew', false], ['in_store', 'other', false]])) return false;
  const r = pick({ weapon: 'torp', rooms });
  return JSON.stringify(r.blasts.map(x => x.id + ':' + x.beat)) === '["in_core_aft:reactor","in_mag_port:secondary_blasts","in_mag_stbd:secondary_blasts"]'
    && r.extras.includes('escape_pods') && r.extras.includes('pieces_still_dying') && !r.extras.includes('chain_blasts_down_spine');
});
check('adapter_opening_follows_the_chosen_split', () => { const r = pick({ weapon: 'torp', rooms: T.roomsFromExport(EXPORTED, [0]) });
  return r.overlays.length === 0 && JSON.stringify(r.blasts.map(x => x.id + ':' + x.beat)) === '["in_core_aft:secondary_blasts","in_mag_port:secondary_blasts","in_mag_stbd:chain_blasts_down_spine"]'; });
check('adapter_refuses_a_nameless_room', () => { try { T.roomsFromExport([{ kind: 'magazine', role: 'magazine', segment: 0 }], [0]); return false; } catch (e) { return true; } });
check('big_kill_without_rooms_has_no_cook_off', () => !pick({ weapon: 'torp', rooms: [] }).tags.includes('cook_off'));
check('melt_cook_off_needs_a_source', () => !pick({ weapon: 'tendril', faction: 'sunward', rooms: [] }).tags.includes('cook_off')
  && pick({ weapon: 'tendril', faction: 'sunward', rooms: [{ id: 'm1', kind: 'magazine', opening: false }] }).tags.includes('cook_off'));
check('ion_final_tags_stay_cold', () => ['sunward', 'hullbreakers', 'eclipse'].every(f => [undefined, [], [{ id: 'r1', kind: 'core', opening: true }]].every(rooms => {
  const r = T.resolve(base, ctx, { weapon: 'ion', cls: 'Cruiser', faction: f, rooms });
  return r.face === 'cold_scar_lights_first' && !r.tags.includes('hot_glow') && !r.tags.includes('melted_flaps') && r.tags.includes('lights_die') && !r.extras.includes('edge_cooling') && !r.candidates.includes('edge_cooling'); })));
check('lance_keeps_edge_cooling', () => { const r = T.resolve(base, ctx, { weapon: 'lance', cls: 'Cruiser', faction: 'sunward', rooms: [] }); return r.tags.includes('hot_glow') && r.extras.includes('edge_cooling'); });
check('unknown_room_kind_fails', () => { const t = copy(); t.overlays.reactor.needs_rooms = ['reactor']; return failsWith(t, 'room_unknown'); });
check('gated_never_breach_is_caught', () => { const t = copy(); t.extras.secondary_blasts.tags.push('fire'); return failsWith(t, 'never_breach'); });

console.log(pass + fail + ' tests, ' + pass + ' pass, ' + fail + ' fail');
process.exit(fail ? 1 : 0);
