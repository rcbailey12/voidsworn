'use strict';
// Issue 2412: the death picker table (godot/fx/data/death_table.json) and its validator. Presentation only (RULEBOOK 7.4).
// Plan: contrib/opus/plans/ship_exteriors_plan.md sections 11.3, 11.4 and 11.7. Playbook: docs/playbooks/deaths_and_hits.md
// "The death picker table". resolve() is the reference picker the later game-side reader must match.
// Run: node contrib/opus/tools/death_table_check.js   (prints PASS or FAIL lines, exits non-zero on a failure)
const fs = require('fs');
const path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const readJson = f => JSON.parse(fs.readFileSync(path.join(ROOT, f), 'utf8'));

// R590: the rules tables and the death table name factions by game id; faction_looks.json keeps the old stems. The looks
// view here answers to both, through godot/rules/data/faction_ids.json.
function gameLooks() {
  const looks = readJson('godot/fx/faction_looks.json');
  const map = readJson('godot/rules/data/faction_ids.json').legacy_to_new || {};
  const view = { ...looks };
  for (const [old, id] of Object.entries(map)) if (looks[old] && !view[id]) view[id] = looks[old];
  return view;
}

function loadContext() {
  const t = readJson('godot/rules/data/tables.json').tables;
  return { W: t.W, FACTIONS: t.FACTIONS, HULLS: t.HULLS, KILL_CAUSES: t.KILL_CAUSES, FAC_WTRAIT: t.FAC_WTRAIT, FAC_WPOOL: t.FAC_WPOOL, looks: gameLooks() };
}
const loadTable = () => readJson('godot/fx/data/death_table.json');

// The rules' own cause for a weapon and trait (rules.gd killCauseOf), before the battery dark roll.
function rulesCause(id, w, trait) {
  const k = w.k;
  if (trait === 'gauss' || k === 'gauss') return 'flay';
  if (trait === 'acid' || trait === 'spines') return 'melt';
  if (k === 'lance' || (trait === 'plasma' && (id === 'turbo' || id === 'hturbo'))) return 'cut';
  if (k === 'torp' || id === 'bombs') return 'big';
  return 'blast';
}
function traitsFor(id, ctx) {
  const fac = Object.keys(ctx.FACTIONS);
  const fielding = fac.filter(f => (ctx.FAC_WPOOL[f] || []).includes(id));
  if (fielding.length) return [...new Set(fielding.map(f => (ctx.FAC_WTRAIT[f] || {})[id] || null))];
  const defined = fac.map(f => (ctx.FAC_WTRAIT[f] || {})[id]).filter(Boolean);
  return defined.length ? [...new Set(defined)] : [null];
}

function hue(c) {
  const [r, g, b] = c, mx = Math.max(r, g, b), mn = Math.min(r, g, b), d = mx - mn;
  const s = mx === 0 ? 0 : d / mx;
  if (d === 0) return { h: 0, s };
  let h = mx === r ? 60 * (((g - b) / d) % 6) : mx === g ? 60 * ((b - r) / d + 2) : 60 * ((r - g) / d + 4);
  if (h < 0) h += 360;
  return { h, s, maxIsBlue: b >= r && b >= g };
}
// A faction's hue rule: forbid ranges apply to saturated colours; require means every colour sits in the range, or is a
// near-white whose strongest channel is blue (violet-white).
function hueBreach(c, rule) {
  const { h, s, maxIsBlue } = hue(c);
  for (const [a, b] of rule.forbid || []) if (s >= 0.25 && h >= a && h <= b) return 'hue ' + h.toFixed(0) + ' in forbidden ' + a + '-' + b;
  if (rule.require) {
    const [a, b] = rule.require;
    if (s >= 0.15 ? !(h >= a && h <= b) : !maxIsBlue) return 'hue ' + h.toFixed(0) + ' (sat ' + s.toFixed(2) + ') outside required ' + a + '-' + b;
  }
  return '';
}
function paletteColour(fac, key, ctx, table) {
  if (Array.isArray(key)) return key;
  const { palette, colour_map: colourMap } = table.factions[fac];
  if (key === 'damage_glow' && !colourMap?.[key]) return ctx.looks[fac].damage_glow;
  const p = String(palette).split('.').reduce((entry, part) => entry?.[part], ctx.looks[fac]);
  if (Array.isArray(p)) return p;
  return p?.[colourMap?.[key] || key];
}

// The room adapter: the exporter's room records (tools/recipe/destruct_v2.py, payload rooms: {name, kind, role, lo, hi,
// segment, spans}) to the picker's {id, kind, opening}. id is the exported name (stable per ship), kind is the canonical role
// (authored kinds such as ecore or bridge are already mapped there), opening is true when the room's owner segment (its
// centre) is one of openingSegments, the segments of the piece the chosen split opens.
function roomsFromExport(rows, openingSegments) {
  const open = new Set((openingSegments || []).map(Number));
  return (rows || []).map(r => {
    if (!r || !r.name || !r.role) throw new Error('room record without a name or role: ' + JSON.stringify(r));
    return { id: String(r.name), kind: String(r.role), opening: open.has(Number(r.segment)) };
  });
}

// Does this death's room data satisfy an entry's needs_rooms? rooms undefined means unknown (the entry is a candidate);
// an array (possibly empty) is the exported room boxes as {id, kind, opening}. Returns the matching rooms, or null.
function roomsFor(e, rooms) {
  if (!e.needs_rooms) return [];
  if (!Array.isArray(rooms)) return null;
  return rooms.filter(r => e.needs_rooms.includes(r.kind) && (e.in !== 'opening' || r.opening));
}

// The reference picker. cause: the rules' cause from the death event (optional); weapon: the death event's weapon id;
// rooms: the exported room boxes of the dying hull (optional; leave it out when the hull has no room data yet).
function resolve(table, ctx, { weapon = '', cls, faction, cause = null, rooms }) {
  const wp = table.weapons[weapon] || table.weapons[''];
  const c = cause || wp.cause;
  const row = table.causes[c];
  const sizeKey = table.class_size[cls] || cls;
  const size = table.sizes[sizeKey];
  const F = table.factions[faction];
  const ov = (F.cause_overrides || {})[c] || {};
  const drop = new Set(wp.cause === c ? wp.drop || [] : []);
  const candidates = [];
  const pick = (group, applies) => Object.entries(table[group]).filter(([k, e]) => {
    if (!applies(e)) return false;
    if (e.tags.length && e.tags.every(t => drop.has(t))) return false;
    const m = roomsFor(e, rooms);
    if (m === null) { candidates.push(k); return false; }
    return !e.needs_rooms || m.length > 0;
  }).map(([k]) => k);
  let face = ov.face || (wp.cause === c && wp.face) || row.face;
  const extras = pick('extras', e => e.sizes.includes(sizeKey) && !e.not_causes.includes(c) && (!e.factions || e.factions.includes(faction)));
  const overlays = pick('overlays', o => o.sizes.includes(sizeKey) && !o.not_causes.includes(c));
  // One blast per source room, shared across every beat that could fire it (plan 11.4 idea 5: no magazine blows twice).
  // Each distinct room id gets the first beat in table.blast_beats whose entry applies and needs that room; an entry left
  // with no room of its own is dropped, so it never fires empty.
  const blasts = [];
  if (Array.isArray(rooms)) {
    const live = { extras, overlays };
    const byId = new Map();
    for (const r of rooms) if (!byId.has(r.id)) byId.set(r.id, r);
    for (const r of [...byId.values()].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))) {
      for (const [group, k] of table.blast_beats) {
        const e = table[group][k];
        if (live[group].includes(k) && roomsFor(e, [r]).length) { blasts.push({ id: r.id, kind: r.kind, beat: k }); break; }
      }
    }
    for (const [group, k] of table.blast_beats) {
      const i = live[group].indexOf(k);
      if (i >= 0 && !blasts.some(b => b.beat === k)) live[group].splice(i, 1);
    }
  }
  let tags = new Set([...row.tags, ...(wp.cause === c ? wp.adds || [] : [])]);
  if (c !== 'dark' && c !== 'melt') for (const t of F.style_tags) tags.add(t);
  for (const k of extras) for (const t of table.extras[k].tags) tags.add(t);
  for (const k of overlays) for (const t of table.overlays[k].tags) tags.add(t);
  for (const d of drop) tags.delete(d);
  if (sizeKey === 'squadron') tags = new Set(['wing_pop']);
  tags = new Set([...tags].map(t => F.swap[t] || t));
  const colourKeys = [...row.colours, ...overlays.flatMap(k => table.overlays[k].colours), ...(ov.colours || [])];
  const colours = [...new Set(colourKeys.map(k => JSON.stringify(k)))].map(s => JSON.parse(s)).map(k => ({ key: k, rgb: paletteColour(faction, k, ctx, table) }));
  return {
    cause: c, size: sizeKey, where: ov.where || row.where, face, parting: row.parting,
    small: size.small ? (sizeKey === 'squadron' ? 'wing_pop' : row.small) : null,
    break_lines: size.break_lines, main_pieces_max: size.main_pieces_max, break_style: F.break_style,
    tags: [...tags].sort(), extras, overlays, candidates: candidates.sort(), blasts, colours,
  };
}

const COMBAT_KEY = /^(dmg|damage|hp|maxhp|shp|shmax|sh|shield|shields|armor|armour|ar|rg|range|scrap|salvage|tow|xp|cost|val|price|acc|accuracy|ev|evasion|crit|kill_cause|killcause|hull_hp|section_hp|round|rounds|turns)$/i;

function validate(table, ctx) {
  const errs = [];
  const err = (id, msg) => errs.push({ id, msg });
  const causeIds = Object.keys(ctx.KILL_CAUSES).sort();
  const tagSet = new Set(table.tags || []);

  // presentation only: no combat field anywhere
  (function walk(o, p) {
    if (Array.isArray(o)) return o.forEach((v, i) => walk(v, p + '[' + i + ']'));
    if (o && typeof o === 'object') for (const [k, v] of Object.entries(o)) {
      if (COMBAT_KEY.test(k)) err('combat_field', p + '.' + k + ' is a combat field (presentation only, RULEBOOK 7.4)');
      walk(v, p + '.' + k);
    }
  })(table, 'table');

  // causes: exactly the rules' kill causes
  const tc = Object.keys(table.causes || {}).sort();
  for (const c of causeIds) if (!tc.includes(c)) err('cause_missing', 'no row for rules cause ' + c);
  for (const c of tc) if (!causeIds.includes(c)) err('cause_unknown', 'unknown cause ' + c);
  for (const [c, row] of Object.entries(table.causes || {})) {
    for (const t of [...row.tags, ...row.never]) if (!tagSet.has(t)) err('tag_unknown', 'cause ' + c + ': unknown tag ' + t);
    if (!table.small_archetypes.includes(row.small)) err('archetype_unknown', 'cause ' + c + ': unknown small archetype ' + row.small);
  }
  for (const [v, c] of Object.entries(table.view_causes || {})) if (!causeIds.includes(c)) err('cause_unknown', 'view cause ' + v + ' -> unknown cause ' + c);

  // weapons: every rules weapon id, the empty id, nothing else but view causes
  const want = new Set([...Object.keys(ctx.W), '', ...Object.keys(table.view_causes || {})]);
  for (const id of want) if (!(id in table.weapons)) err('weapon_missing', 'no entry for weapon id "' + id + '"');
  for (const [id, wp] of Object.entries(table.weapons)) {
    if (!want.has(id)) { err('weapon_unknown', 'unknown weapon id ' + id); continue; }
    if (!causeIds.includes(wp.cause)) err('cause_unknown', 'weapon ' + id + ': unknown cause ' + wp.cause);
    for (const t of [...(wp.adds || []), ...(wp.drop || [])]) if (!tagSet.has(t)) err('tag_unknown', 'weapon ' + id + ': unknown tag ' + t);
    if (ctx.W[id]) {
      if (wp.kind !== ctx.W[id].k) err('weapon_kind', 'weapon ' + id + ': kind ' + wp.kind + ', rules say ' + ctx.W[id].k);
      const rc = traitsFor(id, ctx).map(tr => rulesCause(id, ctx.W[id], tr));
      for (const r of new Set(rc)) if (r !== wp.cause) err('weapon_cause', 'weapon ' + id + ': cause ' + wp.cause + ', rules give ' + r);
      if ((ctx.W[id].k === 'battery' && rc.includes('blast')) !== !!wp.dark_roll) err('weapon_dark_roll', 'weapon ' + id + ': dark_roll must be ' + !wp.dark_roll);
    } else if (id in (table.view_causes || {}) && table.view_causes[id] !== wp.cause) err('weapon_cause', 'view cause ' + id + ' disagrees with its weapon entry');
  }

  // sizes: every rules hull class maps to a size
  for (const [h, v] of Object.entries(ctx.HULLS)) if (!table.sizes[table.class_size[v.cls]]) err('class_unmapped', 'hull ' + h + ' class ' + v.cls + ' has no size');
  for (const [s, sz] of Object.entries(table.sizes)) if (sz.main_pieces_max > 3) err('pieces_over_three', 'size ' + s + ' allows ' + sz.main_pieces_max + ' main pieces (R469: at most three)');

  // factions: every rules faction, break style matches faction_looks
  for (const f of Object.keys(ctx.FACTIONS)) if (!table.factions[f]) err('faction_missing', 'no entry for faction ' + f);
  for (const [f, F] of Object.entries(table.factions)) {
    if (!ctx.FACTIONS[f]) { err('faction_unknown', 'unknown faction ' + f); continue; }
    const style = (ctx.looks[f].death || {}).style;
    if (style && style !== F.break_style) err('break_style', f + ': break_style ' + F.break_style + ', faction_looks says ' + style);
    for (const t of [...F.never, ...F.style_tags, ...Object.keys(F.swap), ...Object.values(F.swap)]) if (!tagSet.has(t)) err('tag_unknown', f + ': unknown tag ' + t);
    for (const c of Object.keys(F.cause_overrides || {})) if (!causeIds.includes(c)) err('cause_unknown', f + ': override for unknown cause ' + c);
  }
  const roomKinds = new Set(table.room_kinds || []);
  for (const group of ['extras', 'overlays']) for (const [k, e] of Object.entries(table[group])) {
    for (const c of e.not_causes) if (!causeIds.includes(c)) err('cause_unknown', group + ' ' + k + ': unknown cause ' + c);
    for (const t of e.tags) if (!tagSet.has(t)) err('tag_unknown', group + ' ' + k + ': unknown tag ' + t);
    for (const z of e.sizes) if (!table.sizes[z]) err('size_unknown', group + ' ' + k + ': unknown size ' + z);
    for (const r of e.needs_rooms || []) if (!roomKinds.has(r)) err('room_unknown', group + ' ' + k + ': unknown room kind ' + r);
    if (e.needs_rooms && !['any', 'opening'].includes(e.in)) err('room_unknown', group + ' ' + k + ': in must be any or opening');
  }
  if (table.extras.secondary_blasts && !(table.extras.secondary_blasts.needs_rooms || []).length) err('room_unknown', 'secondary_blasts must name its source room kinds (one cook-off per tagged source)');
  for (const [group, k] of table.blast_beats || []) if (!(table[group] || {})[k] || !table[group][k].needs_rooms) err('room_unknown', 'blast beat ' + group + '.' + k + ' is not a room-gated entry');
  if (errs.length) return errs;

  // every weapon x size x faction (and every cause the rules can override with), with no room data and with every room
  // kind present (the reactor in the opening piece), resolves inside the Never lists
  const seen = new Set();
  const allRooms = [...roomKinds].map((kind, i) => ({ id: 'room' + i, kind, opening: true }));
  for (const weapon of Object.keys(table.weapons)) for (const size of Object.keys(table.sizes)) for (const faction of Object.keys(table.factions)) {
    const causes = [null, ...(table.weapons[weapon].dark_roll ? ['dark'] : [])];
    for (const cause of causes) for (const rooms of [undefined, allRooms]) {
      const r = resolve(table, ctx, { weapon, cls: size, faction, cause, rooms });
      const F = table.factions[faction], never = new Set([...F.never, ...table.causes[r.cause].never]);
      const where = 'weapon "' + weapon + '" x ' + size + ' x ' + faction + (cause ? ' (' + cause + ')' : '') + (rooms ? ' with rooms' : '');
      for (const t of r.tags) if (never.has(t)) err('never_breach', where + ': tag ' + t + ' is on a Never list');
      for (const c of r.colours) {
        if (!Array.isArray(c.rgb) || c.rgb.length !== 3) { err('colour_missing', where + ': colour ' + c.key + ' not in faction_looks'); continue; }
        const b = hueBreach(c.rgb, F.hue || {});
        const k = faction + ':' + JSON.stringify(c.rgb);
        if (b && !seen.has(k)) { seen.add(k); err('never_breach', where + ': colour ' + c.key + ' ' + JSON.stringify(c.rgb) + ' ' + b); }
      }
    }
  }
  return errs;
}

module.exports = { loadContext, loadTable, validate, resolve, roomsFromExport, rulesCause, hueBreach };

if (require.main === module) {
  const errs = validate(loadTable(), loadContext());
  for (const e of errs) console.log('FAIL ' + e.id + ': ' + e.msg);
  console.log(errs.length ? 'FAIL: death table, ' + errs.length + ' problem(s)' : 'PASS: death table');
  process.exit(errs.length ? 1 : 0);
}
