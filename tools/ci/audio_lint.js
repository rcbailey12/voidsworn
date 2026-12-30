'use strict';
// Static counterpart to audio_check.gd. No imports, playback or generated files.
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '../../godot');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const script = file => read(file).replace(/"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|#.*/g,
  token => token.startsWith('#') ? '' : token);
const object = v => v !== null && typeof v === 'object' && !Array.isArray(v);
const entries = Object.entries;
const own = Object.hasOwn;
const BASELINE = { short: 44, synth: 263, pj: 101, idleTail: 92, unknown: 0 };
const LIT_2D = /^\s*&?(["'])(?:ui|ambient)\1\s*$/, END_STMT = /^[ \t]*(?:#[^\r\n]*)?(?:[;\r\n]|$)/;
// 13 shipped 2D UI/ambient stereo clip sets (15 files). Combat usage overrides this allowlist.
const STEREO_2D = new Set([
  'ambient', 'ui_reward_vault', 'ui_confirm_latch', 'ui_turn_start', 'ui_enemy_turn', 'ui_boss_arrival_long',
  'evt_gravity_well', 'map_fleet_jump', 'ui_module_install', 'ui_click_switch', 'evt_nebula_bed_f2', 'ui_rank_up_f2', 'battle_ambient_bed_waveh',
]);
// 22 temporary pinned legacy combat stereo triples (clip_set, zero_based_index, filename).
const STEREO_PINS = new Set([
  ['wep_sunward_hbattery', 1, 'wep_sunward_hbattery_more_0.ogg'], ['wep_directorate_laser', 1, 'wep_directorate_laser_b_more_0.ogg'],
  ['wep_directorate_turbo', 2, 'wep_directorate_turbo_more_0.ogg'], ['wep_directorate_hturbo', 1, 'wep_directorate_hturbo_more_0.ogg'],
  ['wep_flak_airburst', 1, 'wep_flak_airburst_more_0.ogg'], ['wep_directorate_picket', 1, 'wep_directorate_picket_more_0.ogg'],
  ['wep_chorus_spore_cloud', 1, 'wep_chorus_spore_cloud_more_0.ogg'], ['wep_hullbreaker_scatter', 1, 'wep_hullbreaker_scatter_more_0.ogg'],
  ['wep_chorus_spines', 1, 'wep_chorus_spines_more_0.ogg'], ['wep_ithar_shard', 1, 'wep_ithar_shard_more_0.ogg'],
  ['wep_ithar_needle', 1, 'wep_ithar_needle_more_0.ogg'], ['wep_ithar_needle', 2, 'wep_ithar_needle_more_1.ogg'],
  ['wep_eclipse_gauss_fire', 1, 'wep_eclipse_gauss_fire_ctl_more_0.ogg'], ['wep_chorus_sporeb', 1, 'wep_chorus_sporeb_more_0.ogg'],
  ['imp_metal_light', 1, 'imp_metal_light_more_0.ogg'], ['imp_metal_heavy', 2, 'imp_metal_heavy_more_0.ogg'],
  ['imp_las', 1, 'imp_las_more_0.ogg'], ['imp_bio_flesh', 2, 'imp_bio_flesh_more_0.ogg'],
  ['imp_bio_flesh', 3, 'imp_bio_flesh_more_1.ogg'], ['imp_glass_armor', 1, 'imp_glass_armor_more_0.ogg'],
  ['imp_glass_armor', 2, 'imp_glass_armor_more_1.ogg'], ['shd_hit_absorb', 1, 'shd_hit_absorb_more_0.ogg'],
].map(t => t.join('\0')));

function readHeader(file) {
  let fd = fs.openSync(path.join(root, 'audio/clips', file), 'r'), b = Buffer.alloc(312), off = 0, n = 0;
  try {
    while (off < 312 && (n = fs.readSync(fd, b, off, 312 - off, off)) > 0) off += n;
    return b.subarray(0, off);
  } finally { fs.closeSync(fd); }
}

function oggChannels(b, where) {
  const p = Buffer.isBuffer(b) && b.length >= 28 ? 27 + b[26] : -1;
  need(p >= 28 && b.length >= p + 30 && b.toString('latin1', 0, 4) === 'OggS' && b[4] === 0 && (b[5] & 3) === 2 &&
    b.readUInt32LE(18) === 0 && b[26] > 0 && b[27] === 30 && b[p] === 1 && b.toString('latin1', p + 1, p + 7) === 'vorbis' &&
    b.readUInt32LE(p + 7) === 0 && b.readUInt32LE(p + 12) > 0 && (b[p + 29] & 1) === 1, where + ': invalid Ogg/Vorbis header');
  return b[p + 11];
}

function braceEnd(text, start) {
  let depth = 0;
  for (const m of text.slice(start).matchAll(/"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|[{}]/g))
    if (m[0] === '{') depth++; else if (m[0] === '}' && --depth === 0) return start + m.index + 1;
  return -1;
}

function sfxFn2D(sfx, pos) {
  let start = 0, end = sfx.length;
  for (const fn of sfx.matchAll(/^(?:static\s+)?func\b/gm))
    if (fn.index <= pos) start = fn.index; else { end = fn.index; break; }
  const body = sfx.slice(start, end), cont = /^\s*(?:(?:else|and|or)\b|if\b(?![^\r\n]*:\s*$)|[+\-*/%&|^?:,.])/;
  const assigned = [...body.matchAll(/\.bus\s*=(?!=)([^;\r\n]+)(?=(?:\r?\n[ \t]*)*([^\r\n]*))/g)];
  return !/\bAudioStreamPlayer3D\b|\.set\s*\(\s*&?["']bus["']/.test(body) && assigned.length > 0 && assigned.every(m => LIT_2D.test(m[1]) && !cont.test(m[2]));
}

function need(ok, message) {
  if (!ok) throw new Error(message);
}

// JSON.parse silently drops earlier copies. Scan validated tokens, comparing decoded
// names within each object so even escaped or minified duplicate ids are caught.
function catalog(text, file) {
  let data;
  try { data = JSON.parse(text); } catch (e) { throw new Error(file + ': ' + e.message); }
  need(object(data) && Object.keys(data).length, file + ': expected a nonempty object');
  const stack = [];
  for (const [token, colon] of text.matchAll(/"(?:\\.|[^"\\])*"\s*(:)?|[{}]/g)) {
    if (token === '{') stack.push(new Set());
    else if (token === '}') stack.pop();
    else if (colon) {
      const key = JSON.parse(token.slice(0, -1));
      need(!stack.at(-1).has(key), file + ': duplicate key ' + key);
      stack.at(-1).add(key);
    }
  }
  return data;
}

function load() {
  const references = new Set(), calls = [];
  // Include UI and battle callers, never tests (which list every cue).
  function walk(dir) {
    for (const f of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      const file = dir ? dir + '/' + f.name : f.name;
      if (f.isDirectory() && !['test', 'tools', 'build', 'addons', '.godot'].includes(f.name)) walk(file);
      if (!f.isFile() || !file.endsWith('.gd')) continue;
      const code = script(file);
      for (const [, id] of code.matchAll(/["'](\w+)["']/g)) references.add(id);
      // AnimationPlayer.play also takes strings. Only inspect sound receivers.
      const play = file === 'audio/sfx.gd' ? /\bplay\(\s*["']([^"']*)["']/g
        : /(?:\bsx|sfx|Kit|sound\(\))\.play\(\s*["']([^"']*)["']/g;
      for (const [, id] of code.matchAll(play)) calls.push({ file, id });
    }
  }
  walk('');
  const layout = 'default_bus_layout.tres';
  return {
    references, calls, layout: fs.existsSync(path.join(root, layout)) ? read(layout) : '',
    sfx: script('audio/sfx.gd'), music: script('music/music_player.gd'),
    cues: read('audio/cues.json'), index: read('audio/clips/index.json'),
    files: new Set(fs.readdirSync(path.join(root, 'audio/clips'), { withFileTypes: true })
      .filter(f => f.isFile() && f.name.endsWith('.ogg')).map(f => f.name)),
    stems: JSON.parse(read('rules/data/faction_ids.json')).legacy_to_new,
    tables: JSON.parse(read('rules/data/tables.json')).tables,
    header: readHeader,
  };
}

// This project creates buses at runtime. Also honor named buses in a Godot layout if present.
function buses(sfx, music, layout) {
  const names = new Set(['Master']);
  const gains = sfx.match(/const\s+BUSES\s*:?=\s*\{([^}]*)\}/)?.[1];
  const group = sfx.match(/for k in \[([^\]]+)\]:\s*AudioServer\.add_bus\(/)?.[1];
  const score = music.match(/const\s+BUS\s*:?=\s*"([^"]+)"/)?.[1];
  need(gains && group && score, 'Cannot read runtime bus declarations in sfx.gd or music_player.gd');
  names.add(score);
  for (const [, name] of gains.matchAll(/"([^"]+)"\s*:/g)) names.add(name);
  for (const [, name] of group.matchAll(/"([^"]+)"/g)) names.add(name);
  for (const [, name] of sfx.matchAll(/AudioServer\.set_bus_name\(\w+,\s*"([^"]+)"/g)) names.add(name);
  for (const [, name] of layout.matchAll(/^bus\/\d+\/name\s*=\s*&?"([^"]+)"/gm)) names.add(name);
  for (const code of [sfx, music]) {
    for (const [, bus] of code.matchAll(/(?:\.bus\s*=|get_bus_index\(|set_bus_send\(\w+,)\s*"([^"]+)"/g))
      need(names.has(bus), 'unknown audio bus ' + bus);
  }
  return names;
}

function validVariant(id, variant, stems, tables) {
  const known = stem => stem === 'chorus' || own(stems, stem);
  const [stem, weapon, extra] = variant.split('.');
  if (extra !== undefined) return false;
  if (weapon === undefined) return known(stem) || own(tables.W, stem);
  if (stem === 'craft' && id === 'engine') return known(weapon);
  return known(stem) && tables.FAC_WPOOL[stems[stem] || stem]?.includes(weapon);
}

function inspect({ references, calls, sfx, music, layout, cues, index, files, stems, tables, header = readHeader }) {
  cues = catalog(cues, 'cues.json');
  index = catalog(index, 'clips/index.json');
  const names = buses(sfx, music, layout);
  const indexed = new Set(), used = new Set(), combat = new Set(), ids = new Set(Object.keys(cues));
  for (const [key, takes] of entries(index)) {
    need(key.trim() && Array.isArray(takes) && takes.length, key + ': expected nonempty clip set');
    for (const file of takes) {
      need(files.has(file), key + ': missing clip file ' + file);
      need(!indexed.has(file), key + ': duplicate take ' + file);
      indexed.add(file);
    }
  }
  function clips(key, where, inCombat = false) {
    need(typeof key === 'string' && own(index, key), where + ': missing clip set ' + key);
    used.add(key);
    if (inCombat) combat.add(key);
    return index[key].length;
  }

  // Extra cues installed by _read_data must not shadow JSON ids.
  const sfx2D = [], cueRefs = id => [...sfx.matchAll(new RegExp(`&?["']${id}["']|\\.${id}\\b`, 'g'))]
    .filter(r => !/(?:^|[^\w.])play\s*\(\s*$/.test(sfx.slice(Math.max(0, r.index - 20), r.index))).length;
  for (const m of sfx.matchAll(/_cue_data\[\s*&?["'](\w+)["']\s*\]\s*=(?:\s*(\{|\w+(?=[ \t]*(?:#[^\r\n]*)?(?:[;\r\n]|$))))?/g)) {
    need(!ids.has(m[1]), 'duplicate runtime cue ' + m[1]);
    ids.add(m[1]);
    const def = m[2] && m[2] !== '{' && new RegExp(`\\b(?:const|var)\\s+${m[2]}\\s*(?::\\s*\\w+\\s*)?:?=\\s*\\{`).exec(sfx);
    const open = m[2] === '{' ? m.index + m[0].length - 1 : def ? def.index + def[0].length - 1 : -1;
    const end = open >= 0 ? braceEnd(sfx, open) : -1;
    const bare = def && [...sfx.matchAll(new RegExp(`_cue_data\\[\\s*&?["'](\\w+)["']\\s*\\]\\s*=\\s*${m[2]}(?=[ \\t]*(?:#[^\\r\\n]*)?(?:[;\\r\\n]|$))`, 'g'))];
    const safe = end > open && END_STMT.test(sfx.slice(end)) && (bare ? [...sfx.matchAll(new RegExp(`\\b${m[2]}\\b`, 'g'))].length === 1 + bare.length &&
      bare.every(b => cueRefs(b[1]) === 1) : cueRefs(m[1]) === 1);
    const bs = safe ? [...sfx.slice(open, end).matchAll(/&?["']bus["']\s*:\s*([^,}]+)(?=[,}])/g)] : [];
    if (bs.length && bs.every(b => LIT_2D.test(b[1]))) sfx2D.push([open, end]);
  }
  for (const m of sfx.matchAll(/&?["']s["']\s*:\s*&?["']([^"']+)["']/g)) clips(m[1], 'sfx.gd', !sfx2D.some(([a, b]) => m.index >= a && m.index < b));
  for (const [, bus] of sfx.matchAll(/&?["']bus["']\s*:\s*&?["']([^"']+)["']/g)) need(names.has(bus), 'sfx.gd: invalid bus ' + bus);
  for (const m of sfx.matchAll(/\bclips(?:\s*\[\s*|\s*\.\s*get\s*\(\s*)&?["']([^"']+)["']/g)) clips(m[1], 'sfx.gd', !sfxFn2D(sfx, m.index));
  for (const { file, id } of calls) need(ids.has(id), file + ': unknown play cue ' + id);

  const short = [], debt = { synth: [], pj: [], idleTail: [], unknown: [] };
  let rows = 0;
  function fields(row, where, required, allowed) {
    need(object(row), where + ': expected object');
    for (const key of required) need(Number.isFinite(row[key]), where + ': missing or invalid ' + key);
    for (const key of Object.keys(row))
      if (!required.includes(key) && !allowed.includes(key)) debt.unknown.push(where + '.' + key);
    if (allowed.includes('synth') && own(row, 'synth')) {
      need(Array.isArray(row.synth), where + ': invalid synth');
      debt.synth.push(where);
    }
    for (const key of ['duration', 'lead', 'span', 'end_rate'])
      if (own(row, key)) need(Number.isFinite(row[key]), where + ': invalid ' + key);
  }
  // Count supplied profiles here. wave_hi_mix_check.gd::_check_take_gain_coverage
  // uses WeaponMix.bands and body_sets to catch missing reachable profiles.
  function mixCount(bands, where, inCombat) {
    need(object(bands) && Object.keys(bands).length, where + ': invalid take_gain_db bands');
    const lengths = [];
    for (const [band, profile] of entries(bands)) {
      need(/^\d+$/.test(band) && (Array.isArray(profile) || object(profile) && Object.keys(profile).length),
        where + ': invalid mix band ' + band);
      if (object(profile)) for (const key of Object.keys(profile)) clips(key, where, inCombat);
      for (const trims of Array.isArray(profile) ? [profile] : Object.values(profile)) {
        need(Array.isArray(trims) && trims.length && trims.every(Number.isFinite), where + ': invalid trims');
        lengths.push(trims.length);
      }
    }
    return Math.min(...lengths);
  }

  for (const [id, cue] of entries(cues)) {
    need(/^[a-z][a-z0-9_]*$/.test(id), 'invalid cue id ' + JSON.stringify(id));
    need(references.has(id), id + ': no production cue reference');
    fields(cue, id, ['g', 'max', 'gap', 'defer', 'pri', 'spj', 'duck'],
      ['bus', 'salvo', 'tail', 'pj', 'layers', 'synth', 'variants', 'take_gain_db', 'duration', 'lead', 'loop']);
    need(names.has(cue.bus), id + ': invalid bus ' + cue.bus);
    const inCombat = cue.bus !== 'ui' && cue.bus !== 'ambient';
    need(Number.isInteger(cue.max) && cue.max > 0 && cue.gap >= 0 && cue.defer >= 0, id + ': invalid max/gap/defer');
    need(Number.isInteger(cue.pri) && cue.pri >= 0 && cue.pri <= 4, id + ': invalid pri ' + cue.pri);
    if (cue.defer > 0 && cue.gap > 0)
      need(cue.defer + 1e-9 >= 1.65 * cue.gap, id + ': defer ' + cue.defer + ' < 1.65 * gap (' + cue.gap + ')');
    need(cue.salvo === null || typeof cue.salvo === 'string' && cue.salvo.length, id + ': invalid salvo');
    if (cue.salvo || own(cue, 'tail')) need(Number.isFinite(cue.tail), id + ': invalid tail');
    if (!cue.salvo && own(cue, 'tail')) debt.idleTail.push(id);
    if (own(cue, 'pj')) {
      need(Number.isFinite(cue.pj), id + ': invalid pj');
      debt.pj.push(id);
    }
    if (own(cue, 'loop')) need(typeof cue.loop === 'boolean', id + ': invalid loop');
    const { variants = {}, take_gain_db: mix = {} } = cue;
    need(object(variants) && object(mix), id + ': invalid variants or take_gain_db');
    for (const key of Object.keys(mix)) need(!key || own(variants, key), id + ': unknown mix variant ' + key);
    for (const [variant, row] of [['', cue], ...entries(variants)]) {
      const where = variant ? id + ':' + variant : id;
      if (row !== cue) {
        need(validVariant(id, variant, stems, tables), where + ': invalid variant id ' + variant);
        fields(row, where, [], ['replace', 'layers', 'synth', 'lead', 'duration']);
        if (own(row, 'replace')) need(typeof row.replace === 'boolean', where + ': invalid replace');
      }
      need(Array.isArray(row.layers) && row.layers.length, where + ': expected nonempty layers');
      const counts = row.layers.map((layer, i) => {
        const at = where + '.layers[' + i + ']';
        fields(layer, at, ['g', 'r', 'd'], ['s', 'pj', 'span', 'end_rate']);
        need(layer.pj === null || Number.isFinite(layer.pj), at + ': invalid pj');
        return clips(layer.s, at, inCombat);
      });
      // S14-5.8: frequent weapons, impacts, blasts and main buttons, per base/variant.
      // _mixed_layers rolls calibrated trims (including rate reprises), not raw files.
      const mixed = own(mix, variant);
      if (mixed || /^(gun_|salvo_|lance|torp|gauss_|hit|shield|patter_|pop$|boom_|ui_(click|hover)$)/.test(id)) {
        rows++;
        const takes = mixed ? mixCount(mix[variant], where, inCombat) : Math.max(...counts);
        if (takes < 4) short.push(where + '=' + takes);
      }
    }
  }
  for (const file of files) need(indexed.has(file), 'unindexed clip ' + file);
  for (const key of Object.keys(index)) need(used.has(key), 'unused clip set ' + key);
  for (const [key, takes] of entries(index)) {
    const allow2D = STEREO_2D.has(key) && !combat.has(key);
    takes.forEach((file, i) => {
      const where = `${key}[${i}] (${file})`, ch = oggChannels(header(file), where);
      if (ch === 1) return;
      need(ch === 2, `${where}: expected mono or allowed stereo, got ${ch} channels`);
      need(allow2D || STEREO_PINS.has(`${key}\0${i}\0${file}`),
        `${where}: stereo clip not allowed${STEREO_2D.has(key) && combat.has(key) ? ' in combat' : ''}`);
    });
  }
  return { rows, items: { short, ...debt } };
}

function audit(input, limits = BASELINE) {
  const { rows, items } = inspect(input);
  const errors = [], report = [];
  for (const [key, list] of entries(items)) {
    const label = key === 'short' ? '<4 takes of ' + rows : 'unread/redundant ' + key;
    const delta = list.length - limits[key];
    const line = label + ': ' + list.length + ' (limit ' + limits[key] + ', drift ' + (delta > 0 ? '+' : '') + delta + ')';
    report.push(line);
    if (delta > 0) errors.push(line + ': ' + list.join(', '));
  }
  need(!errors.length, errors.join('\n'));
  return report.join('\n');
}

module.exports = { load, inspect, audit, STEREO_2D, STEREO_PINS };
if (require.main === module) {
  try { console.log('PASS audio_lint\n' + audit(load())); }
  catch (e) { console.error('FAIL audio_lint: ' + e.message); process.exitCode = 1; }
}
