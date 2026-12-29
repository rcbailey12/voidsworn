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

function inspect({ references, calls, sfx, music, layout, cues, index, files, stems, tables }) {
  cues = catalog(cues, 'cues.json');
  index = catalog(index, 'clips/index.json');
  const names = buses(sfx, music, layout);
  const indexed = new Set(), used = new Set(), ids = new Set(Object.keys(cues));
  for (const [key, takes] of entries(index)) {
    need(key.trim() && Array.isArray(takes) && takes.length, key + ': expected nonempty clip set');
    for (const file of takes) {
      need(files.has(file), key + ': missing clip file ' + file);
      need(!indexed.has(file), key + ': duplicate take ' + file);
      indexed.add(file);
    }
  }
  function clips(key, where) {
    need(typeof key === 'string' && own(index, key), where + ': missing clip set ' + key);
    used.add(key);
    return index[key].length;
  }

  // Extra cues installed by _read_data must not shadow JSON ids.
  for (const [, id] of sfx.matchAll(/_cue_data\["(\w+)"\]\s*=/g)) {
    need(!ids.has(id), 'duplicate runtime cue ' + id);
    ids.add(id);
  }
  for (const [, key] of sfx.matchAll(/"s"\s*:\s*"([^"]+)"/g)) clips(key, 'sfx.gd');
  for (const [, bus] of sfx.matchAll(/"bus"\s*:\s*"([^"]+)"/g)) need(names.has(bus), 'sfx.gd: invalid bus ' + bus);
  for (const [, key] of sfx.matchAll(/\bclips\["([^"]+)"\]/g)) clips(key, 'sfx.gd');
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
  function mixCount(bands, where) {
    need(object(bands) && Object.keys(bands).length, where + ': invalid take_gain_db bands');
    const lengths = [];
    for (const [band, profile] of entries(bands)) {
      need(/^\d+$/.test(band) && (Array.isArray(profile) || object(profile) && Object.keys(profile).length),
        where + ': invalid mix band ' + band);
      if (object(profile)) for (const key of Object.keys(profile)) clips(key, where);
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
        return clips(layer.s, at);
      });
      // S14-5.8: frequent weapons, impacts, blasts and main buttons, per base/variant.
      // _mixed_layers rolls calibrated trims (including rate reprises), not raw files.
      const mixed = own(mix, variant);
      if (mixed || /^(gun_|salvo_|lance|torp|gauss_|hit|shield|patter_|pop$|boom_|ui_(click|hover)$)/.test(id)) {
        rows++;
        const takes = mixed ? mixCount(mix[variant], where) : Math.max(...counts);
        if (takes < 4) short.push(where + '=' + takes);
      }
    }
  }
  for (const file of files) need(indexed.has(file), 'unindexed clip ' + file);
  for (const key of Object.keys(index)) need(used.has(key), 'unused clip set ' + key);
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

module.exports = { load, inspect, audit };
if (require.main === module) {
  try { console.log('PASS audio_lint\n' + audit(load())); }
  catch (e) { console.error('FAIL audio_lint: ' + e.message); process.exitCode = 1; }
}
