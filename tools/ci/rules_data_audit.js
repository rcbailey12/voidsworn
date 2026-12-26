#!/usr/bin/env node
'use strict';
// Refs #4657. Read-only. Use --report for the inventory, --json for both sections.
const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { scanGdScript, isTestFile } = require('./gd_graph');
const { walkGodotFiles } = require('./select_local_checks');
const { TABLE_PATHS, CAMPAIGN_ONLY_KEYS, findOverlap } = require('../../godot/rules/tools/table_layout');

const root = path.resolve(__dirname, '../..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const json = file => JSON.parse(read(file));
const gd = file => scanGdScript(read('godot/' + file));
const record = v => v !== null && typeof v === 'object' && !Array.isArray(v);
const has = (obj, key) => obj != null && Object.hasOwn(obj, key) && obj[key] != null;
const list = value => Array.isArray(value) ? value : [];

// Match the receiver in masked code so comments and quoted examples cannot add requirements.
function tableReads({ code, masked }) {
  const direct = new Set(), defaults = new Set(), members = [];
  for (const m of masked.matchAll(/\bTB\s*(?:\.\s*([A-Z]\w*)|\.\s*(get)\s*\(\s*|\[\s*)/g)) {
    if (m[1]) {
      direct.add(m[1]);
      const subscript = /^\s*\[\s*["'](\w+)["']\s*\]/.exec(code.slice(m.index + m[0].length));
      if (subscript) members.push([m[1], subscript[1]]);
    } else {
      const key = /^["'](\w+)["']/.exec(code.slice(m.index + m[0].length))?.[1];
      if (key) (m[2] ? defaults : direct).add(key);
    }
  }
  return { direct, defaults, members };
}

function requiredKeys(rules, campaign, rulesDoc, merged, errors) {
  const header = rulesDoc.required;
  const declaration = campaign.code.match(/\bconst\s+REQUIRED_TABLES\s*:?=\s*\[([^\]]*)\]/);
  const required = Array.from(declaration?.[1].matchAll(/["'](\w+)["']/g) ?? [], m => m[1]);
  if (!required.length) errors.push('campaign.gd: missing REQUIRED_TABLES');
  if (!list(header).length || header.some(k => typeof k !== 'string' || !k))
    errors.push('tables.json: invalid required list');
  const battle = tableReads(rules), run = tableReads(campaign);
  // A19 explicitly treats CLS_NAME as advisory. Campaign defaults it, but the
  // battle hit breakdown reads TB.CLS_NAME directly. Keep that exposure visible.
  const mandatory = new Set([...list(header), ...[...battle.direct].filter(k => k !== 'CLS_NAME')]);
  const combined = new Set([...required, ...run.direct]);
  for (const k of mandatory) if (!has(rulesDoc.tables, k)) errors.push('tables.json missing ' + k);
  for (const k of combined) if (!has(merged, k) && !mandatory.has(k)) errors.push('merged tables missing ' + k);
  for (const [table, key] of [...battle.members, ...run.members])
    if (has(merged, table) && !has(merged[table], key)) errors.push('missing TB.' + table + '.' + key);
  return { battle, run, mandatory, combined };
}

// Derive.boon_fx is a match with literal dictionary returns. Compare field names,
// leaving numeric balance and evaluation of GDScript expressions to Godot.
function boonEffects() {
  const body = gd('rules/derive.gd').code.split(/^(?:static )?func boon_fx\(/m)[1]?.split(/^(?:static )?func /m)[0];
  const effects = new Map();
  for (const [, id, fields] of body?.matchAll(/^\s*["'](\w+)["']\s*:\s*return\s*\{([^}]*)\}/gm) ?? [])
    effects.set(id, Array.from(fields.matchAll(/["'](\w+)["']\s*:/g), m => m[1]).sort());
  return effects;
}

function checkBoons(t, ref, errors) {
  const effects = boonEffects();
  const count = list(t.RARITY).length;
  if (!count) errors.push('empty RARITY');
  for (const table of ['BOON_FX', 'BOON_D', 'BOON_NEED'])
    for (const id of Object.keys(t[table] ?? {})) ref(table, 'BOONS', id);
  for (const id of effects.keys()) ref('derive.gd boon_fx', 'BOONS', id);
  for (const [id, boon] of Object.entries(t.BOONS ?? {})) {
    const patrons = list(boon?.duo);
    for (const p of patrons.length ? patrons : [boon?.p]) ref('BOONS.' + id, 'PATRONS', p);
    const expected = effects.get(id);
    if (!expected?.length) errors.push('derive.gd missing boon_fx for ' + id);
    const fx = t.BOON_FX?.[id], descriptions = t.BOON_D?.[id];
    const face = t.REWARD_FACE?.['boon:' + id];
    for (const fig of [face?.fig, face?.fig2])
      if (fig?.k && !expected?.includes(fig.k)) errors.push('REWARD_FACE.boon:' + id + ' unknown effect ' + fig.k);
    for (const [key, rows] of [['BOON_FX', fx], ['BOON_D', descriptions]]) {
      if (!Array.isArray(rows) || rows.length !== count)
        errors.push(key + '.' + id + ' needs ' + count + ' rarities');
    }
    for (let i = 0; i < count; i++) {
      const row = fx?.[i], where = 'BOON_FX.' + id + '[' + i + ']';
      if (!record(row) || !Object.keys(row).length) errors.push(where + ' missing effect');
      else {
        if (expected && Object.keys(row).sort().join() !== expected.join())
          errors.push(where + ' expected effects ' + expected.join(', '));
        for (const [name, value] of Object.entries(row))
          if (!Number.isFinite(value) && !(typeof value === 'string' && /^#d:[0-9a-f]{16}$/i.test(value)))
            errors.push(where + ' invalid ' + name);
      }
      if (typeof descriptions?.[i] !== 'string' || !descriptions[i].trim())
        errors.push('BOON_D.' + id + '[' + i + '] missing description');
    }
  }
}

function checkReferences(t, errors) {
  const ref = (from, target, id) => {
    if (typeof id !== 'string' || !id || !has(t[target], id))
      errors.push(from + ' -> missing ' + target + '.' + id);
  };
  const refs = (from, target, ids) => {
    if (!Array.isArray(ids)) errors.push(from + ' expected a list of ' + target + ' ids');
    else for (const id of ids) ref(from, target, id);
  };
  checkBoons(t, ref, errors);
  const canonical = new Set([...Object.values(json('godot/rules/data/faction_ids.json').legacy_to_new), 'chorus']);
  for (const id of canonical) ref('faction_ids', 'FACTIONS', id);
  for (const [id, fac] of Object.entries(t.FACTIONS ?? {})) {
    if (!canonical.has(id)) errors.push('unknown FACTIONS.' + id);
    refs('FACTIONS.' + id + '.roster', 'HULLS', fac?.roster);
    ref('FACTIONS.' + id + '.boss', 'HULLS', fac?.boss);
    if (fac?.sq != null) ref('FACTIONS.' + id + '.sq', 'HULLS', fac.sq);
  }
  for (const key of ['FAC_PRICE', 'SHOP_DISCOUNT', 'STORY_BEAT3', 'FAC_REGION', 'FAC_MAP', 'FAC_GATES',
    'FAC_WTRAIT', 'FAC_WNAMES', 'FAC_WPOOL', 'FAC_VERBS', 'BOSS_FAC', 'BOSS_CMD', 'FACTION_AI', 'RAM_FAC',
    'HUNTER_FAC', 'HUNTER_ADAPT_FAC', 'HUNTER_VOICE', 'CAPTAINS', 'WIN_TITLE', 'RUN_ENDING', 'FAC_RULES',
    'MOVE_RULES', 'MOD_NAMES', 'RELIC_NAMES', 'RUN_WORD', 'MORE_SHIP_NAMES', 'ARC_VARIANT', 'FNAMES',
    'SHIELD_POOL_FAC', 'SHIELD_COV_FAC']) refs(key, 'FACTIONS', Object.keys(t[key] ?? {}));
  refs('RUN_FACTIONS', 'FACTIONS', t.RUN_FACTIONS);
  refs('RUN_FACTIONS', 'STORY_BEAT3', t.RUN_FACTIONS);
  for (const pool of list(t.SECTOR_POOL)) refs('SECTOR_POOL', 'FACTIONS', pool);
  for (const key of ['CMD_RIDERS', 'MASTERY_I_FX', 'LINEAGE_TREES']) refs(key, 'ADMIRALS', Object.keys(t[key] ?? {}));
  for (const [id, adm] of Object.entries(t.ADMIRALS ?? {})) {
    ref('ADMIRALS.' + id, 'FACTIONS', adm?.fac);
    refs('ADMIRALS.' + id, 'HULLS', adm?.start);
  }
  for (const key of ['HULLS', 'HULL_VARIANTS']) {
    for (const [id, hull] of Object.entries(t[key] ?? {})) {
      const from = key + '.' + id;
      if (hull?.fac != null || (key === 'HULLS' && !hull?.sq)) ref(from, 'FACTIONS', hull?.fac);
      if (hull?.base != null || key === 'HULL_VARIANTS') ref(from, 'HULLS', hull?.base);
      if (hull?.ab != null) ref(from, 'ABILITIES', hull.ab);
      for (const weapon of list(hull?.w)) ref(from, 'W', weapon?.[0]);
    }
  }
  for (const [fac, traits] of Object.entries(t.FAC_WTRAIT ?? {})) {
    refs('FAC_WTRAIT.' + fac, 'W', Object.keys(traits ?? {}));
    refs('FAC_WTRAIT.' + fac, 'WTRAITS', Object.values(traits ?? {}));
  }
  for (const [from, target] of [['FAC_WPOOL', 'W'], ['FAC_REGION', 'REGIONS'], ['FAC_MAP', 'MAP_NAME']])
    for (const [id, ids] of Object.entries(t[from] ?? {})) refs(from + '.' + id, target, ids);
  for (const [id, row] of Object.entries(t.REGIONS ?? {})) refs('REGIONS.' + id, 'MAP_NAME', row?.route);
  for (const key of ['ENC_POOL', 'BOSS_ENC', 'ENC_SPECIAL']) refs(key, 'ENCOUNTERS', t[key]);
  for (const [id, row] of Object.entries(t.ENCOUNTERS ?? {})) refs('ENCOUNTERS.' + id, 'SHAPES', row?.shapes);
  for (const [id, row] of Object.entries(t.MAP_ARCHETYPES ?? {})) {
    refs('MAP_ARCHETYPES.' + id, 'ENCOUNTERS', row?.encounters);
    refs('MAP_ARCHETYPES.' + id, 'ARENAS', row?.arenas);
  }
  refs('CINDER_PRIZES', 'HULLS', t.CINDER_PRIZES);
  refs('RELIC_CARDS', 'RELICS', Object.keys(t.RELIC_CARDS ?? {}));
  const rewardTables = { boon: 'BOONS', perk: 'PERKS', refit: 'MODULES' };
  for (const key of Object.keys(t.REWARD_FACE ?? {})) {
    const [kind, id, extra] = key.split(':');
    if (extra != null || !Object.hasOwn(rewardTables, kind)) errors.push('invalid REWARD_FACE.' + key);
    else ref('REWARD_FACE.' + key, rewardTables[kind], id);
  }
  if (has(t, 'SERVICE_STOPS')) refs('SERVICE_STOPS', 'NODE_INFO', t.SERVICE_STOPS);
  checkEvents(t, ref, refs, errors);
}

function checkEvents(t, ref, refs, errors) {
  const events = new Set();
  for (const event of list(t.EVENTS)) {
    const id = event?.id;
    if (!id || typeof id !== 'string' || events.has(id)) errors.push('invalid or duplicate EVENTS id ' + id);
    else events.add(id);
  }
  if (!events.has(t.EVENT_FALLBACK)) errors.push('EVENT_FALLBACK -> missing EVENTS.' + t.EVENT_FALLBACK);
  for (const event of list(t.EVENTS)) {
    const from = 'EVENTS.' + event?.id;
    refs(from, 'FACTIONS', Object.keys(event?.v ?? {}));
    refs(from, 'FACTIONS', event?.not ?? []);
    for (const card of [event, ...Object.values(event?.v ?? {})]) {
      for (const option of list(card?.o)) {
        const reward = option?.r;
        if (reward?.fight != null) ref(from, 'FACTIONS', reward.fight);
        for (const key of ['queue', 'winQueue']) {
          if (has(reward, key) && !events.has(reward[key].evId))
            errors.push(from + '.' + key + ' -> missing EVENTS.' + reward[key].evId);
        }
      }
    }
  }
}

// Literal references only. A write with no named reader can still enter a save.
function sourceInventory() {
  const fields = ['_calledUsed', 'aiActive', 'gravAssist', 'pdRefit', 'emerg'];
  const functions = ['log_', 'passable', 'treeInEnemyFront', 'take_structured_events'];
  const names = new RegExp('\\b(' + [...fields, ...functions].join('|') + ')\\b', 'g');
  const candidates = {};
  for (const name of fields) candidates[name] = { writes: 0, otherReferences: 0 };
  for (const name of functions) candidates[name] = { definitions: 0, productionCalls: 0, testCalls: 0 };
  for (const file of walkGodotFiles(path.join(root, 'godot'), new Set(['.gd'])).sort()) {
    const src = read('godot/' + file);
    if (src.search(names) < 0) continue;
    const { code, masked } = scanGdScript(src);
    for (const m of code.matchAll(names)) {
      const name = m[1], row = candidates[name];
      const before = code.slice(0, m.index), after = code.slice(m.index + name.length);
      if (fields.includes(name)) {
        if (/\[\s*["']$/.test(before) && /^["']\s*\]\s*=(?!=)/.test(after)) row.writes++;
        else row.otherReferences++;
      } else if (masked.startsWith(name, m.index) && /^\s*\(/.test(after)) {
        if (/\bfunc\s+$/.test(before)) row.definitions++;
        else if (isTestFile(file)) row.testCalls++;
        else row.productionCalls++;
      }
    }
  }
  const { take_structured_events, ...others } = candidates;
  const api = gd('rules/battle_api.gd').code;
  const capture = api.split(/^func _round_capture\(/m)[1]?.split(/^func /m)[0] ?? '';
  return {
    candidates: others,
    serialization: {
      packsBattleState: /["']B["']\s*:\s*R\.B\b/.test(capture) && /\bSnap\.pack\(root\)/.test(capture),
      note: 'Round snapshots can include B and unit fields. Literal counts cannot establish safe removal.',
    },
    structured_events_q: { method: 'take_structured_events', ...take_structured_events },
  };
}

// Reuse the project-wide caller scan across in-memory table mutations.
let inventory;
function advisoryReport(t, keys, rules, campaign) {
  inventory ??= sourceInventory();
  const defaults = {};
  for (const k of new Set([...keys.run.defaults, ...keys.battle.defaults])) {
    defaults[k] = { present: has(t, k), required: keys.mandatory.has(k) || keys.combined.has(k),
      directBattleRead: keys.battle.direct.has(k) };
  }
  const shadowedConstants = [];
  for (const [file, source] of [['rules.gd', rules], ['campaign.gd', campaign]]) {
    for (const [, key] of source.masked.matchAll(/\bconst\s+(\w+)/g)) {
      if (!has(t, key)) continue;
      const pattern = new RegExp('\\b' + key + '\\b');
      const lines = source.masked.split('\n').flatMap((line, i) => pattern.test(line) ? [i + 1] : []);
      shadowedConstants.push({ file, key, lines });
    }
  }
  const noLiteralReadInRulesOrCampaign = Object.keys(t).filter(k => !keys.battle.direct.has(k) && !keys.run.direct.has(k)
    && !Object.hasOwn(defaults, k)).sort();
  return { defaults, shadowedConstants, noLiteralReadInRulesOrCampaign, ...structuredClone(inventory) };
}

// Inject full JSON documents as { rules, campaign }. Seals are checked separately
// by the loader. Do not reseal fixtures or shadow missing rules with the overlay.
function auditData({ rules = json(TABLE_PATHS[0]), campaign = json(TABLE_PATHS[1]) } = {}) {
  const errors = [];
  if (!record(rules?.tables) || !record(campaign?.tables))
    return { ok: false, errors: ['Invalid rules or campaign tables envelope'], advisory: {} };
  const battle = gd('rules/rules.gd'), run = gd('campaign/campaign.gd');
  for (const key of findOverlap(rules.tables, campaign.tables)) errors.push('duplicate table ' + key);
  for (const key of Object.keys(campaign.tables))
    if (!CAMPAIGN_ONLY_KEYS.includes(key)) errors.push('unexpected campaign overlay key ' + key);
  for (const key of CAMPAIGN_ONLY_KEYS)
    if (Object.hasOwn(rules.tables, key)) errors.push('campaign-only key in rules ' + key);
  const merged = { ...rules.tables, ...campaign.tables };
  const keys = requiredKeys(battle, run, rules, merged, errors);
  checkReferences(merged, errors);
  return { ok: !errors.length, errors: [...new Set(errors)].sort(), advisory: advisoryReport(merged, keys, battle, run) };
}

if (require.main === module) {
  const { values } = parseArgs({ options: { json: { type: 'boolean' }, report: { type: 'boolean' } } });
  let result;
  try {
    result = auditData();
  } catch (error) {
    result = { ok: false, errors: [error.message], advisory: {} };
  }
  if (values.json) console.log(JSON.stringify(result, null, 2));
  else {
    console.log((result.ok ? 'PASS' : 'FAIL') + ' rules_data_audit strict checks');
    for (const error of result.errors) console.log('  ' + error);
    console.log('Advisory inventory (non-failing)' + (values.report ? '' : ' available with --report'));
    if (values.report) console.log(JSON.stringify(result.advisory, null, 2));
  }
  if (!result.ok) process.exitCode = 1;
}

module.exports = { auditData };
