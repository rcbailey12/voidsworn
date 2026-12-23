#!/usr/bin/env node
'use strict';
// Refs #4221, Refs #4206.
// Fast (< 1 s) static impact selector for local pre-push Godot headless checks.
// Usage:
//   node tools/ci/select_local_checks.js [--base origin/main] [--files f1,f2,...]
//     [--max-checks 35] [--budget-sec 60] [--jobs 4] [--committed-only] [--diff-commit <sha>] [--json]
const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { execFileSync } = require('node:child_process');
const { headlessRows, WIDE_READ_CHECKS } = require('./select_checks');

const ROOT = path.resolve(__dirname, '../..');
const GODOT_DIR = path.join(ROOT, 'godot');

const DEFAULT_MAX_CHECKS = 35;
const DEFAULT_BUDGET_SEC = 60;
// Bounded single-check cap for required proofs (direct tests and invariant anchors) at the default 60s budget
// so an essential check measured slightly above 60s (e.g. wreck_contact_check at 71s) is not silently dropped.
// Tighter explicit caller budgets (< DEFAULT_BUDGET_SEC) stay strictly capped at budgetSec.
const DEFAULT_REQUIRED_SINGLE_CAP_SEC = 90;
const DEFAULT_JOBS = 4;
const DEFAULT_CHECK_SEC = 10;
const HUB_FANOUT_LIMIT = 25;
const TOKEN_DF_LIMIT = 25;
const TOP_DIFF_TOKENS = 5;
const MAX_HELPER_FANOUT = 3;

// Small reviewed table of high-signal cross-cutting invariant anchors.
const INVARIANT_ANCHORS = [
  {
    id: 'fx_shaders_bank',
    files: [
      'godot/fx/fx_shaders.gd',
      'godot/gen/shaders/shader_bank_manifest.txt',
      'godot/render/shader_bank.gd',
      'godot/tools/ci/vertex_probe.gd',
    ],
    checks: ['wave6c_1542_perf_check', 'smoke_lighting_check', 'explosion_alignment_4183_check'],
    reason: 'shader bank and smoke shader contract',
  },
  {
    id: 'fx_warmup_death_paint',
    files: ['godot/fx/fx.gd', 'godot/fx/fx_death.gd'],
    diffPattern: /\b(?:_warm_hull_meshes|warm_mats|warm_wreck|cut_stale_fallback|cut_job|cut_prev|skip_paint|build_pieces|death_priority|pilot_scrap|_prepare_death_cut|_wreck_paint_deadline|_break_up_when_ready|warm)\b/i,
    checks: ['lossless_perf_4037_check', 'weapon_layer_atlas_check'],
    reason: 'fx warmup and death paint cap invariant',
  },
  {
    id: 'fx_breach_lod',
    files: ['godot/fx/fx_breach.gd', 'godot/fx/fx_destruct_proxy.gd'],
    checks: ['breach_lod_plates_perf_check'],
    reason: 'breach surface LOD preservation and proxy cache invariant',
  },
  {
    id: 'render_battle_shadows',
    files: ['godot/render/look.gd', 'godot/scenes/battle/battle.gd'],
    diffPattern: /\b(?:apply_shadow_zoom|shadow_reach|eased_radius|SHADOW_PARALLEL|directional_shadow|key_light|_shadow_low)\b/i,
    checks: ['phase5eb_perf_check', 'phase5e_shadow_load_check'],
    reason: 'battle shadow split zoom and plate reuse invariant',
  },
  {
    id: 'thrust_profile_movement',
    files: ['godot/fx/thrust_profile.gd', 'godot/render/altitude_band.gd'],
    checks: ['movement_stage2_check'],
    reason: 'faction thrust personality and altitude band contract',
  },
  {
    id: 'fx_hull_rupture_shader',
    files: ['godot/fx/fx_hull.gd'],
    diffPattern: /\b(?:fx_hn|fx_pd_n|fx_ax|fx_keep_skin|fx_hull_n|fx_mouth_count|fx_mouths|fx_crack|fx_armour|fx_gcraze|plane_d|soot)\b/i,
    checks: ['chorus_rupture_check'],
    reason: 'hull wound shader source contract',
  },
  {
    id: 'fx_weapons_layers',
    files: ['godot/fx/fx_weapons.gd', 'godot/fx/layers/', 'tools/blender/vfx/weapon_layers/'],
    checks: ['weapon_layers_check', 'weapon_layer_atlas_check'],
    reason: 'weapon layer volley routing and baked atlas invariant',
  },
  {
    id: 'station_kit',
    files: [
      'tools/blender/kits/hegemony_station/debris.py',
      'tools/blender/kits/hegemony_station/production_finish.py',
    ],
    checks: ['station_look_3986_check'],
    reason: 'station kit export invariant',
  },
  {
    id: 'audio_catalog',
    files: ['godot/audio/sfx.gd', 'godot/audio/cues.json', 'godot/music/music_player.gd'],
    checks: ['audio_check', 'wave_hi_mix_check', 'music_check'],
    reason: 'audio cue and music routing invariant',
  },
  // Issue 4242: the leaf modules split out of battle.gd. battle.gd, the only game script that preloads them, is a hub past
  // HUB_FANOUT_LIMIT, so without these a leaf-only edit selects next to nothing. Each lists the checks that drive that
  // module through its battle.gd facades, and any that loads it directly (issue 4273: m4a_blockers_comets_check calls
  // battle_flight.gd _rock_box and _rock_boxes on the drawn rocks).
  {
    id: 'battle_flight_leaf',
    files: ['godot/scenes/battle/battle_flight.gd'],
    checks: ['movement_flight_check', 'movement_stage2_check', 'nose_first_check', 'movement_playback_check',
      'turn_curve_3066_check', 'm4a_blockers_comets_check'],
    reason: 'battle flight and glide planning, rest poses and bands',
  },
  {
    id: 'battle_arc_fans_leaf',
    files: ['godot/scenes/battle/battle_arc_fans.gd'],
    checks: ['fan_range_test', 'battle_reads_1446_check', 'wave2a_hud_check', 'hud_polish_4302_check'],
    reason: 'battle firing-arc fans and reach-cell outlines',
  },
  {
    id: 'battle_volley_math_leaf',
    files: ['godot/scenes/battle/battle_volley_math.gd'],
    checks: ['volley_float_echo_3775_check', 'battle_feedback_1481_check', 'hit_timing_check', 'shield_overlap_check',
      'miss_on_hit_3111_check', 'fire_ux_4073_check'],
    reason: 'battle volley arrivals, shield-break picks and summary-float echoes',
  },
  // Issue 4249: the leaf modules split out of fx_death.gd. fx_death.gd, the only script that preloads them, is a hub past
  // HUB_FANOUT_LIMIT, so without these a leaf-only edit selects nothing. Each lists registered checks that drive that
  // module, directly or through its fx_death.gd aliases and facades, all inside the default budget.
  {
    id: 'fx_death_cut_types_leaf',
    files: ['godot/fx/fx_death_cut_types.gd'],
    checks: ['death_cut_worker_race_3499_check', 'battle_cut_lanes_2336_check', 'battle_rebuild_2336_check',
      'threaded_placeholder_cut_3250_check'],
    reason: 'death cut CutWork and CutAbort handoff, cap roles',
  },
  {
    id: 'fx_death_plan_math_leaf',
    files: ['godot/fx/fx_death_plan_math.gd'],
    checks: ['death_cut_worker_race_3499_check', 'added_joint_tear_2429_check', 'meridian_death_4103_check',
      'authored_interiors_check'],
    reason: 'fracture plan point functions (break sides, paths, piece assignment)',
  },
  {
    id: 'fx_death_section_leaf',
    files: ['godot/fx/fx_death_section.gd'],
    checks: ['section_fit_3290_check', 'death_interiors_check', 'death_cut_worker_race_3499_check',
      'threaded_placeholder_cut_3250_check', 'death_authored_check'],
    reason: 'death section fit, kit and UV charts',
  },
  {
    id: 'fx_death_peel_leaf',
    files: ['godot/fx/fx_death_peel.gd'],
    checks: ['death_interiors_check', 'death_cut_worker_race_3499_check'],
    reason: 'Sunward peel overhangs and interior carve',
  },
  // Issue 4253: the last three leaves split out of fx_death.gd (Wave B3 of 4239), anchored the same way.
  {
    id: 'fx_death_tears_leaf',
    files: ['godot/fx/fx_death_tears.gd'],
    checks: ['death_interiors_check', 'meridian_death_4103_check', 'death_cut_worker_race_3499_check'],
    reason: 'open-bay polish, end-cap breach and Sunward label tear geometry',
  },
  {
    id: 'fx_death_caps_leaf',
    files: ['godot/fx/fx_death_caps.gd'],
    checks: ['death_interiors_check', 'death_authored_check', 'authored_interiors_check', 'destruction_steps_check',
      'death_cut_worker_race_3499_check'],
    reason: 'death cut seal loops, cap outlines, forged lips and petals',
  },
  {
    id: 'fx_death_leash_leaf',
    files: ['godot/fx/fx_death_leash.gd'],
    checks: ['wreck_contact_check', 'wreck_hex_check', 'death_cost_check'],
    reason: 'wreck leash: anchored pieces brake, steer and rest inside their hex',
  },
];

const STOP_WORDS = new Set([
  'true', 'false', 'null', 'void', 'func', 'static', 'const', 'class', 'extends', 'return',
  'elif', 'else', 'match', 'while', 'break', 'continue', 'pass', 'self', 'super', 'await',
  'signal', 'enum', 'export', 'preload', 'load', 'assert', 'print', 'printerr', 'push_error',
  'push_warning', 'bool', 'float', 'String', 'Array', 'Dictionary', 'Variant', 'Vector2',
  'Vector3', 'Vector3i', 'Color', 'Transform3D', 'Basis', 'AABB', 'Node', 'Node3D', 'Control',
  'Object', 'RefCounted', 'Resource', 'SceneTree', 'Mesh', 'ArrayMesh', 'BoxMesh', 'MeshInstance3D',
  'ShaderMaterial', 'StandardMaterial3D', 'Material', 'Texture2D', 'Image', 'PackedScene',
  'PackedVector3Array', 'PackedInt32Array', 'PackedFloat32Array', 'PackedStringArray',
  'PackedVector2Array', 'FileAccess', 'DirAccess', 'ResourceLoader', 'ProjectSettings',
  'Time', 'Math', 'name', 'path', 'file', 'line', 'text', 'data', 'type', 'kind', 'size',
  'count', 'index', 'value', 'item', 'items', 'list', 'dict', 'args', 'opts', 'mode', 'state',
  'flag', 'keys', 'values', 'append', 'clear', 'empty', 'is_empty', 'has_meta', 'get_meta',
  'set_meta', 'remove_meta', 'add_child', 'queue_free', 'free', 'root', 'world', 'ship',
  'ships', 'unit', 'units', 'check', 'checks', 'fail', 'fails', 'failures', 'test', 'tests',
  'quit', 'init', '_init', '_run', '_check', '_ready', '_process', 'process_frame', 'call_deferred',
  'is_instance_valid', 'is_equal_approx', 'absf', 'maxf', 'minf', 'maxi', 'mini', 'clampf',
  'range', 'float', 'roundi', 'floori', 'ceili', 'sqrt', 'length', 'normalized', 'position',
  'rotation', 'scale', 'transform', 'global_transform', 'visible', 'mesh', 'material',
  'surface_get_format', 'get_children', 'get_parent', 'child', 'children', 'node', 'holder',
  'label', 'message', 'result', 'results', 'expected', 'actual', 'before', 'after', 'delta',
  'step', 'steps', 'frame', 'frames', 'time', 'seed', 'color', 'tint', 'alpha', 'width',
  'height', 'depth', 'radius', 'center', 'origin', 'axis', 'normal', 'point', 'points',
  'from', 'into', 'with', 'without', 'when', 'then', 'that', 'this', 'only', 'both', 'each',
  'every', 'first', 'last', 'next', 'prev', 'temp', 'local', 'global', 'default', 'custom',
  'none', 'high', 'medium', 'quality', 'faction', 'class_name', 'guard', 'GUARD', 'check_guard',
]);

const REF_PATTERN = new RegExp([
  /#[^\r\n]*|"""[\s\S]*?"""|'''[\s\S]*?'''/,
  /(?:\bextends[ \t]+|\b(?:preload|load|FileAccess\.(?:get_\w+|file_exists|open(?:_\w+)?)|ResourceLoader\.exists)\s*\(\s*)(["'])([^"'\r\n]+)\1/,
  /"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'/,
].map(p => p.source).join('|'), 'g');

const TSCN_EXT_PATTERN = /\[ext_resource\b[^\]]*\bpath="([^"]+)"/g;
const CLASS_NAME_PATTERN = /^\s*class_name\s+([A-Za-z_][A-Za-z0-9_]*)\b/m;
const IDENT_PATTERN = /\b[A-Za-z_][A-Za-z0-9_]{3,}\b/g;
const LITERAL_PATTERN = /(?:"((?:\\.|[^"\\\r\n]){3,80})"|'((?:\\.|[^'\\\r\n]){3,80})')/g;
const UNREGISTERED_CHECK_PATTERN = /^godot\/.+\/test\/[^/]+_check\.gd$/;

function normalizePath(p) {
  return String(p || '').replace(/\\/g, '/').replace(/^\.\//, '');
}

function covers(patterns, file) {
  return patterns.some(entry => (entry.endsWith('/') ? file.startsWith(entry) : file === entry));
}

function resolveRef(scriptRel, ref) {
  if (!ref) return '';
  if (ref.startsWith('res://')) {
    const clean = path.posix.normalize(ref.slice(6));
    if (!clean || clean.startsWith('../') || path.posix.isAbsolute(clean)) return '';
    return 'godot/' + clean;
  }
  if (ref.includes('://')) return '';
  const joined = path.posix.normalize(path.posix.join('godot', path.posix.dirname(scriptRel), ref));
  if (!joined || joined.startsWith('../') || path.posix.isAbsolute(joined)) return '';
  return joined;
}

function parseHeadlessChecks(godotDir = GODOT_DIR) {
  const listPath = path.join(godotDir, 'tools/ci/godot_checks.txt');
  const raw = fs.readFileSync(listPath, 'utf8');
  return [...headlessRows(raw, true)].map(row => ({ ...row, repoPath: 'godot/' + row.script }));
}

function parseCheckTimes(godotDir = GODOT_DIR) {
  const timesPath = path.join(godotDir, 'tools/ci/godot_check_times.txt');
  const times = new Map();
  if (!fs.existsSync(timesPath)) return times;
  for (const line of fs.readFileSync(timesPath, 'utf8').split(/\r?\n/)) {
    const m = /^([a-zA-Z0-9_-]+)\s+(\d+(?:\.\d+)?)\s*$/.exec(line.trim());
    if (m) times.set(m[1], Number(m[2]));
  }
  return times;
}

function walkGodotFiles(godotDir, exts) {
  const out = [];
  const skipDirs = new Set(['.godot', 'gen', '.import']);
  const stack = [''];
  while (stack.length) {
    const relDir = stack.pop();
    const absDir = relDir ? path.join(godotDir, relDir) : godotDir;
    let entries;
    try {
      entries = fs.readdirSync(absDir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.isDirectory()) {
        if (!skipDirs.has(entry.name)) {
          stack.push(relDir ? relDir + '/' + entry.name : entry.name);
        }
      } else if (entry.isFile()) {
        const ext = path.extname(entry.name).toLowerCase();
        if (exts.has(ext)) {
          out.push(relDir ? relDir + '/' + entry.name : entry.name);
        }
      }
    }
  }
  return out;
}

function extractScriptRefs(scriptRel, source) {
  const refs = new Set();
  for (const match of source.matchAll(REF_PATTERN)) {
    const ref = match[2];
    if (!ref) continue;
    const resolved = resolveRef(scriptRel, ref);
    if (resolved) refs.add(resolved);
  }
  // Catch relative tool references like "../tools/blender/vfx/weapon_layers".
  for (const match of source.matchAll(/(["'])\.\.\/(tools\/[^"'\r\n]+)\1/g)) {
    refs.add(normalizePath(match[2]));
  }
  return refs;
}

function extractTokens(source) {
  const tokens = new Set();
  for (const match of source.matchAll(IDENT_PATTERN)) {
    const tok = match[0];
    if (!STOP_WORDS.has(tok)) tokens.add(tok);
  }
  return tokens;
}

function extractLiterals(source) {
  const lits = new Set();
  for (const match of source.matchAll(LITERAL_PATTERN)) {
    const raw = (match[1] ?? match[2] ?? '').trim();
    if (raw.length < 4 || raw.startsWith('res://') || raw.startsWith('user://')) continue;
    if (/^[a-zA-Z0-9_.\-/: ]+$/.test(raw) && !STOP_WORDS.has(raw)) {
      lits.add(raw);
    }
    // Also index inner identifiers inside shader or expression assertions like code.contains("...").
    for (const inner of raw.matchAll(IDENT_PATTERN)) {
      const tok = inner[0];
      if (!STOP_WORDS.has(tok)) lits.add(tok);
    }
  }
  return lits;
}

function buildIndex(godotDir = GODOT_DIR) {
  const checks = parseHeadlessChecks(godotDir);
  const times = parseCheckTimes(godotDir);
  const files = walkGodotFiles(godotDir, new Set(['.gd', '.tscn']));

  const scriptSources = new Map();
  const scriptRefs = new Map();
  const classNameToFile = new Map();
  const tscnToScripts = new Map();

  for (const rel of files) {
    const abs = path.join(godotDir, rel);
    let src;
    try {
      src = fs.readFileSync(abs, 'utf8');
    } catch {
      continue;
    }
    const repoPath = 'godot/' + rel;
    if (rel.endsWith('.tscn')) {
      const scripts = new Set();
      for (const m of src.matchAll(TSCN_EXT_PATTERN)) {
        const resolved = resolveRef(rel, m[1]);
        if (resolved && resolved.endsWith('.gd')) scripts.add(resolved);
      }
      if (scripts.size) tscnToScripts.set(repoPath, scripts);
      continue;
    }
    scriptSources.set(repoPath, src);
    const refs = extractScriptRefs(rel, src);
    scriptRefs.set(repoPath, refs);
    const cn = CLASS_NAME_PATTERN.exec(src);
    if (cn) classNameToFile.set(cn[1], repoPath);
  }

  // Expand .tscn references into their attached .gd scripts and resolve class_name edges.
  for (const [repoPath, src] of scriptSources.entries()) {
    const refs = scriptRefs.get(repoPath);
    for (const ref of [...refs]) {
      if (ref.endsWith('.tscn') && tscnToScripts.has(ref)) {
        for (const s of tscnToScripts.get(ref)) refs.add(s);
      }
    }
    if (classNameToFile.size) {
      for (const match of src.matchAll(IDENT_PATTERN)) {
        const target = classNameToFile.get(match[0]);
        if (target && target !== repoPath) refs.add(target);
      }
    }
  }

  const checkByName = new Map();
  const checkByPath = new Map();
  const directRefDf = new Map();
  const checkRecords = checks.map((c, idx) => {
    const directDeps = new Set(scriptRefs.get(c.repoPath) || []);
    directDeps.delete(c.repoPath);
    for (const dep of directDeps) {
      directRefDf.set(dep, (directRefDf.get(dep) || 0) + 1);
    }
    const rec = {
      idx,
      ...c,
      seconds: times.get(c.name) ?? DEFAULT_CHECK_SEC,
      directDeps,
      hop2Deps: new Map(), // targetPath -> viaPath
    };
    checkByName.set(c.name, rec);
    checkByPath.set(c.repoPath, rec);
    return rec;
  });

  // Compute 2-hop non-hub graph and low-frequency token/literal inverted indexes.
  const tokenDf = new Map();
  const literalDf = new Map();
  const testTokensList = new Array(checkRecords.length);
  const testLiteralsList = new Array(checkRecords.length);

  for (const rec of checkRecords) {
    for (const mid of rec.directDeps) {
      const fanout = directRefDf.get(mid) || 0;
      if (fanout > HUB_FANOUT_LIMIT) continue;
      const midRefs = scriptRefs.get(mid);
      if (!midRefs) continue;
      for (const target of midRefs) {
        if (target === rec.repoPath || rec.directDeps.has(target)) continue;
        if (!rec.hop2Deps.has(target)) rec.hop2Deps.set(target, mid);
      }
    }

    const src = scriptSources.get(rec.repoPath) || '';
    const tokens = extractTokens(src);
    const literals = extractLiterals(src);

    // Inherit tokens from dedicated test helpers (e.g., weapon_layer_atlas_check -> pilot_layer_checks).
    for (const mid of rec.directDeps) {
      if ((directRefDf.get(mid) || 0) <= MAX_HELPER_FANOUT && mid.includes('/test/')) {
        const helperSrc = scriptSources.get(mid);
        if (helperSrc) {
          for (const t of extractTokens(helperSrc)) tokens.add(t);
          for (const l of extractLiterals(helperSrc)) literals.add(l);
        }
      }
    }

    testTokensList[rec.idx] = tokens;
    testLiteralsList[rec.idx] = literals;
    for (const t of tokens) tokenDf.set(t, (tokenDf.get(t) || 0) + 1);
    for (const l of literals) literalDf.set(l, (literalDf.get(l) || 0) + 1);
  }

  const tokenToTests = new Map();
  const literalToTests = new Map();
  for (const rec of checkRecords) {
    for (const t of testTokensList[rec.idx]) {
      if ((tokenDf.get(t) || 0) <= TOKEN_DF_LIMIT) {
        let bucket = tokenToTests.get(t);
        if (!bucket) {
          bucket = [];
          tokenToTests.set(t, bucket);
        }
        bucket.push(rec.idx);
      }
    }
    for (const l of testLiteralsList[rec.idx]) {
      if ((literalDf.get(l) || 0) <= TOKEN_DF_LIMIT) {
        let bucket = literalToTests.get(l);
        if (!bucket) {
          bucket = [];
          literalToTests.set(l, bucket);
        }
        bucket.push(rec.idx);
      }
    }
  }

  return {
    checks: checkRecords,
    checkByName,
    checkByPath,
    directRefDf,
    tokenDf,
    literalDf,
    tokenToTests,
    literalToTests,
  };
}

function stripLineComment(line) {
  // Strip GDScript '#' and GLSL '//' comments outside quoted strings.
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '\\' && (inSingle || inDouble)) {
      i++;
      continue;
    }
    if (ch === '"' && !inSingle) inDouble = !inDouble;
    else if (ch === '\'' && !inDouble) inSingle = !inSingle;
    else if (!inSingle && !inDouble) {
      if (ch === '#') return line.slice(0, i);
      if (ch === '/' && line[i + 1] === '/') return line.slice(0, i);
    }
  }
  return line;
}

function extractDiffSignals(diffText, allowedFiles = null) {
  const enclosingFuncs = new Set();
  const changedTokens = new Set();
  const changedLiterals = new Set();
  const rawByFile = new Map();
  if (!diffText) return { enclosingFuncs, changedTokens, changedLiterals, rawByFile };

  const allowed = allowedFiles ? new Set(allowedFiles.map(normalizePath)) : null;
  let currentFile = '';
  let active = false;

  for (const line of diffText.split(/\r?\n/)) {
    if (line.startsWith('diff --git ')) {
      const m = /^diff --git a\/(.+?) b\/(.+)$/.exec(line);
      currentFile = m ? normalizePath(m[2]) : '';
      active = Boolean(currentFile) && (!allowed || allowed.has(currentFile));
      continue;
    }
    if (!active) continue;
    if (line.startsWith('@@ ')) {
      const fnMatch = /@@[^@]*@@\s*(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)/.exec(line);
      if (fnMatch && fnMatch[1].length >= 4 && !STOP_WORDS.has(fnMatch[1])) {
        enclosingFuncs.add(fnMatch[1]);
        changedTokens.add(fnMatch[1]);
      }
      continue;
    }
    if ((line.startsWith('+') && !line.startsWith('+++')) || (line.startsWith('-') && !line.startsWith('---'))) {
      const body = stripLineComment(line.slice(1));
      if (!body.trim()) continue;
      rawByFile.set(currentFile, (rawByFile.get(currentFile) || '') + body + '\n');
      for (const m of body.matchAll(IDENT_PATTERN)) {
        const tok = m[0];
        if (!STOP_WORDS.has(tok)) changedTokens.add(tok);
      }
      for (const m of body.matchAll(LITERAL_PATTERN)) {
        const raw = (m[1] ?? m[2] ?? '').trim();
        if (raw.length >= 4 && !raw.startsWith('res://') && !raw.startsWith('user://') && !STOP_WORDS.has(raw)) {
          changedLiterals.add(raw);
        }
        for (const inner of raw.matchAll(IDENT_PATTERN)) {
          if (!STOP_WORDS.has(inner[0])) changedTokens.add(inner[0]);
        }
      }
    }
  }

  return { enclosingFuncs, changedTokens, changedLiterals, rawByFile };
}

function getGitChanges({ base = 'origin/main', committedOnly = false, diffCommit = '', cwd = ROOT } = {}) {
  const git = (...args) => execFileSync('git', args, {
    cwd,
    encoding: 'utf8',
    windowsHide: true,
    maxBuffer: 64 * 1024 * 1024,
  });

  if (diffCommit) {
    const sha = git('rev-parse', '--verify', '--end-of-options', diffCommit + '^{commit}').trim();
    const namesRaw = git('diff-tree', '--no-commit-id', '--name-only', '--no-renames', '-r', '-z', sha);
    const files = [...new Set(namesRaw.split('\0').filter(Boolean).map(normalizePath))].sort();
    const diffText = git('show', '--format=', '--no-renames', '-U1', sha);
    return { files, diffText };
  }

  const tip = git('rev-parse', '--verify', '--end-of-options', base + '^{commit}').trim();
  const merge = git('merge-base', tip, 'HEAD').trim();
  const diffNames = (...refs) => git('diff', '--name-only', '--no-renames', '-z', ...refs, '--');
  let names = diffNames(merge + '..HEAD');
  if (!committedOnly) {
    names += diffNames('--cached', 'HEAD') + diffNames() + git('ls-files', '--others', '--exclude-standard', '-z');
  }
  const files = [...new Set(names.split('\0').filter(Boolean).map(normalizePath))].sort();
  let diffText = git('diff', '--no-renames', '-U1', merge + '..HEAD', '--');
  if (!committedOnly) {
    diffText += '\n' + git('diff', '--no-renames', '-U1', '--cached', 'HEAD', '--');
    diffText += '\n' + git('diff', '--no-renames', '-U1', '--');
  }
  return { files, diffText };
}

function isGameRelatedFile(file) {
  if (file.startsWith('godot/')) return true;
  return INVARIANT_ANCHORS.some(a => covers(a.files, file));
}

function selectLocalChecks({
  files = [],
  diffText = '',
  maxChecks = DEFAULT_MAX_CHECKS,
  budgetSec = DEFAULT_BUDGET_SEC,
  jobs = DEFAULT_JOBS,
  godotDir = GODOT_DIR,
  index = null,
} = {}) {
  const t0 = Date.now();
  const normFiles = [...new Set(files.map(normalizePath).filter(Boolean))].sort();
  const idx = index || buildIndex(godotDir);
  const N = idx.checks.length;

  const effJobsEarly = Math.max(1, Number(jobs) || DEFAULT_JOBS);
  const effMaxEarly = Math.max(1, Number(maxChecks) || DEFAULT_MAX_CHECKS);
  const effBudgetEarly = Number(budgetSec) >= 0 ? Number(budgetSec) : DEFAULT_BUDGET_SEC;
  const requiredSingleCapEarly = effBudgetEarly > 0
    ? (effBudgetEarly >= DEFAULT_BUDGET_SEC ? Math.max(effBudgetEarly, DEFAULT_REQUIRED_SINGLE_CAP_SEC) : effBudgetEarly)
    : Infinity;

  const gameFiles = normFiles.filter(isGameRelatedFile);
  if (!gameFiles.length) {
    return {
      files: normFiles,
      selected: [],
      skipped: [],
      extendedProof: [],
      deferredRequired: [],
      totalRegistered: N,
      matchedCandidates: 0,
      skippedCount: N,
      skippedCandidates: 0,
      estimatedCpuSec: 0,
      estimatedWallSec: 0,
      maxChecks: effMaxEarly,
      budgetSec: effBudgetEarly,
      requiredSingleCapSec: Number.isFinite(requiredSingleCapEarly) ? requiredSingleCapEarly : 0,
      jobs: effJobsEarly,
      elapsedMs: Date.now() - t0,
    };
  }

  const diffSignals = extractDiffSignals(diffText, gameFiles);
  const hasDiff = diffSignals.rawByFile.size > 0;

  const scores = new Float64Array(N);
  const isDirect = new Uint8Array(N);
  const reasonsByIdx = Array.from({ length: N }, () => []);
  const unregisteredDirect = [];

  // 1. Direct tests (added or edited registered headless checks, plus newly created unregistered *_check.gd).
  for (const file of gameFiles) {
    const rec = idx.checkByPath.get(file);
    if (rec) {
      isDirect[rec.idx] = 1;
      scores[rec.idx] += 1000;
      reasonsByIdx[rec.idx].push('direct-test:' + file);
    } else if (UNREGISTERED_CHECK_PATTERN.test(file)) {
      const script = file.slice('godot/'.length);
      if (fs.existsSync(path.join(godotDir, script))) {
        unregisteredDirect.push({
          rec: {
            idx: -1,
            name: path.posix.basename(script, '.gd'),
            script,
            path: file,
            kind: 'headless',
            setup: '-',
            args: '-',
            repoPath: file,
            seconds: DEFAULT_CHECK_SEC,
            unregistered: true,
          },
          direct: true,
          score: 1000,
          reasons: ['direct-test:' + file + ' (unregistered)'],
        });
      }
    }
  }

  // 2. Direct 1-hop and 2-hop non-hub static dependency graph (IDF weighted).
  const changedStems = new Set(
    gameFiles
      .filter(f => f.endsWith('.gd') && !f.includes('/test/'))
      .map(f => path.posix.basename(f, '.gd'))
      .filter(s => s.length >= 4)
  );

  for (const rec of idx.checks) {
    let directScore = 0;
    const directHits = [];
    for (const file of gameFiles) {
      if (rec.directDeps.has(file)) {
        const df = idx.directRefDf.get(file) || 1;
        const idf = Math.log((N + 1) / (df + 1));
        const weight = df <= HUB_FANOUT_LIMIT ? 2.4 : 0.65;
        directScore += idf * weight;
        directHits.push(`${path.posix.basename(file)}(df=${df})`);
      }
    }
    if (directScore > 0) {
      scores[rec.idx] += Math.min(directScore, 24);
      reasonsByIdx[rec.idx].push('direct-ref:' + directHits.slice(0, 3).join(','));
    }

    let hop2Score = 0;
    const hop2Hits = [];
    for (const file of gameFiles) {
      if (rec.hop2Deps.has(file)) {
        const via = rec.hop2Deps.get(file);
        const df = Math.max(idx.directRefDf.get(file) || 1, idx.directRefDf.get(via) || 1);
        const idf = Math.log((N + 1) / (df + 1));
        hop2Score += idf * 1.1;
        hop2Hits.push(`${path.posix.basename(file)}<-${path.posix.basename(via)}`);
      }
    }
    if (hop2Score > 0) {
      scores[rec.idx] += Math.min(hop2Score, 10);
      reasonsByIdx[rec.idx].push('2hop-ref:' + hop2Hits.slice(0, 2).join(','));
    }

    // Light stem match (e.g., foo.gd -> foo_check.gd).
    for (const stem of changedStems) {
      if (rec.name === stem + '_check' || rec.name === stem + '_test' || rec.name.startsWith(stem + '_')) {
        scores[rec.idx] += 6.0;
        reasonsByIdx[rec.idx].push('stem-match:' + stem);
        break;
      }
    }
  }

  // 3. Diff-hunk symbol & string-literal IDF matcher (top-K diminishing returns per test).
  if (hasDiff) {
    const perTestHits = new Map(); // testIdx -> Map<label, score>
    const addHit = (testIdx, label, val) => {
      let map = perTestHits.get(testIdx);
      if (!map) {
        map = new Map();
        perTestHits.set(testIdx, map);
      }
      const prev = map.get(label) || 0;
      if (val > prev) map.set(label, val);
    };

    for (const tok of diffSignals.changedTokens) {
      const tests = idx.tokenToTests.get(tok);
      if (!tests) continue;
      const df = idx.tokenDf.get(tok) || 1;
      const idf = Math.log((N + 1) / (df + 1));
      const mult = diffSignals.enclosingFuncs.has(tok) ? 1.55 : 1.15;
      const val = idf * mult;
      for (const testIdx of tests) addHit(testIdx, tok, val);
    }

    for (const lit of diffSignals.changedLiterals) {
      const tests = idx.literalToTests.get(lit);
      if (!tests) continue;
      const df = idx.literalDf.get(lit) || 1;
      const idf = Math.log((N + 1) / (df + 1));
      const val = idf * 1.55;
      for (const testIdx of tests) addHit(testIdx, '"' + lit + '"', val);
    }

    for (const [testIdx, hitMap] of perTestHits.entries()) {
      const top = [...hitMap.entries()]
        .sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))
        .slice(0, TOP_DIFF_TOKENS);
      const sum = Math.min(36, top.reduce((acc, [, v]) => acc + v, 0));
      if (sum > 0) {
        scores[testIdx] += sum;
        reasonsByIdx[testIdx].push('diff-idf:' + top.slice(0, 4).map(([k]) => k).join(','));
      }
    }
  }

  // 4. Small reviewed invariant anchor table.
  for (const anchor of INVARIANT_ANCHORS) {
    const matchedFiles = gameFiles.filter(f => covers(anchor.files, f));
    if (!matchedFiles.length) continue;
    let boost = 50.0;
    let detail = anchor.reason;
    if (anchor.diffPattern) {
      if (hasDiff) {
        const matchedDiff = matchedFiles.some(f => anchor.diffPattern.test(diffSignals.rawByFile.get(f) || ''));
        if (matchedDiff) {
          boost = 55.0;
          detail = anchor.reason + ' (diff match)';
        } else {
          boost = 0;
        }
      } else {
        boost = 24.0;
        detail = anchor.reason + ' (file-only mode)';
      }
    }
    if (boost <= 0) continue;
    for (const checkName of anchor.checks) {
      const rec = idx.checkByName.get(checkName);
      if (!rec) continue;
      scores[rec.idx] += boost;
      reasonsByIdx[rec.idx].push(`anchor:${anchor.id}(${detail})`);
    }
  }

  // Put the workflow's campaign reads after edited tests, ahead of ranked neighbours.
  if (gameFiles.some(file => file.startsWith('godot/'))) {
    for (const script of WIDE_READ_CHECKS) {
      const rec = idx.checkByPath.get('godot/' + script);
      if (!rec) continue;
      scores[rec.idx] += 500;
      reasonsByIdx[rec.idx].push('campaign-read');
    }
  }

  // Rank candidates deterministically.
  const candidates = [...unregisteredDirect];
  for (const rec of idx.checks) {
    if (scores[rec.idx] <= 0) continue;
    candidates.push({
      rec,
      direct: Boolean(isDirect[rec.idx]),
      score: Number(scores[rec.idx].toFixed(2)),
      reasons: reasonsByIdx[rec.idx],
    });
  }

  candidates.sort((a, b) => {
    if (a.direct !== b.direct) return a.direct ? -1 : 1;
    if (b.score !== a.score) return b.score - a.score;
    if (a.rec.seconds !== b.rec.seconds) return a.rec.seconds - b.rec.seconds;
    return a.rec.name < b.rec.name ? -1 : a.rec.name > b.rec.name ? 1 : 0;
  });

  // Enforce maxChecks and parallel wall-clock budgetSec strictly from candidate #1 (direct tests sorted first).
  // Required proofs (direct edited tests and invariant anchors) get a bounded extended single-check cap
  // (DEFAULT_REQUIRED_SINGLE_CAP_SEC) only at or above the default budget, while still obeying total cpuBudget
  // and maxChecks. Any required proof omitted for budget or max-checks is surfaced in deferredRequired.
  const effJobs = effJobsEarly;
  const effMax = effMaxEarly;
  const effBudget = effBudgetEarly;
  const cpuBudget = effBudget > 0 ? effBudget * effJobs : Infinity;
  const singleCap = effBudget > 0 ? effBudget : Infinity;
  const requiredSingleCap = requiredSingleCapEarly;
  const isRequiredProof = cand => cand.direct || cand.reasons.some(r => r.startsWith('anchor:'));

  const selected = [];
  const skipped = [];
  const extendedProof = [];
  const deferredRequired = [];
  let cpuSec = 0;
  let maxSingleSec = 0;

  for (const cand of candidates) {
    const required = isRequiredProof(cand);
    const candSingleCap = required ? requiredSingleCap : singleCap;
    const makeSkipped = reason => ({
      name: cand.rec.name,
      script: cand.rec.script,
      path: 'godot/' + cand.rec.script,
      kind: cand.rec.kind || 'headless',
      seconds: cand.rec.seconds,
      direct: cand.direct,
      ...(cand.rec.unregistered ? { unregistered: true } : {}),
      score: cand.score,
      reasons: cand.reasons,
      reason,
    });
    if (selected.length >= effMax) {
      const entry = makeSkipped('max-checks');
      skipped.push(entry);
      if (required) deferredRequired.push(entry);
      continue;
    }
    if (effBudget > 0 && (cand.rec.seconds > candSingleCap || cpuSec + cand.rec.seconds > cpuBudget)) {
      const entry = makeSkipped('budget');
      skipped.push(entry);
      if (required) deferredRequired.push(entry);
      continue;
    }
    selected.push(cand);
    if (required && effBudget > 0 && cand.rec.seconds > effBudget) {
      extendedProof.push({
        name: cand.rec.name,
        script: cand.rec.script,
        path: 'godot/' + cand.rec.script,
        seconds: cand.rec.seconds,
        direct: cand.direct,
        reasons: cand.reasons,
      });
    }
    cpuSec += cand.rec.seconds;
    if (cand.rec.seconds > maxSingleSec) maxSingleSec = cand.rec.seconds;
  }

  const outSelected = selected.map(({ rec, direct, score, reasons }) => ({
    name: rec.name,
    script: rec.script,
    path: 'godot/' + rec.script,
    kind: rec.kind || 'headless',
    setup: rec.setup,
    args: rec.args,
    seconds: rec.seconds,
    direct,
    ...(rec.unregistered ? { unregistered: true } : {}),
    score,
    reasons,
  }));

  const estimatedWallSec = outSelected.length
    ? Math.ceil(Math.max(maxSingleSec, cpuSec / effJobs))
    : 0;
  const selectedRegisteredCount = outSelected.filter(x => !x.unregistered).length;

  return {
    files: normFiles,
    selected: outSelected,
    skipped,
    extendedProof,
    deferredRequired,
    totalRegistered: N,
    matchedCandidates: candidates.length,
    skippedCount: N - selectedRegisteredCount,
    skippedCandidates: skipped.length,
    estimatedCpuSec: Math.round(cpuSec),
    estimatedWallSec,
    maxChecks: effMax,
    budgetSec: effBudget,
    requiredSingleCapSec: Number.isFinite(requiredSingleCap) ? requiredSingleCap : 0,
    jobs: effJobs,
    elapsedMs: Date.now() - t0,
  };
}

function formatSummary(result) {
  const lines = [];
  lines.push(
    `Selected ${result.selected.length} of ${result.totalRegistered} headless Godot checks ` +
    `(est ~${result.estimatedWallSec}s wall on ${result.jobs} workers, ${result.estimatedCpuSec}s cpu; ` +
    `resolved in ${result.elapsedMs} ms)`
  );
  for (const item of result.selected) {
    lines.push(
      `  godot/${item.script} (${item.seconds}s, score=${item.score}) - ${item.reasons.join('; ')}`
    );
  }
  if (result.extendedProof && result.extendedProof.length) {
    const ext = result.extendedProof.map(x => `${x.name} (${x.seconds}s)`).join(', ');
    lines.push(
      `Extended required proof (> ${result.budgetSec}s single cap, <= ${result.requiredSingleCapSec}s): ${ext}`
    );
  }
  if (result.deferredRequired && result.deferredRequired.length) {
    const def = result.deferredRequired.map(x => `${x.name} (${x.seconds}s, ${x.reason})`).join(', ');
    lines.push(
      `Deferred required proof (omitted by budget/max-checks; run --full or CI): ${def}`
    );
  }
  lines.push(
    `Skipped ${result.skippedCount} of ${result.totalRegistered} registered checks ` +
    `(${result.skippedCandidates} lower-ranked or over-budget candidates; use --full or CI for complete suite)`
  );
  return lines.join('\n');
}

function parseIntOpt(raw, name, fallback, min = 0) {
  if (raw === undefined) return fallback;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < min) {
    throw new Error(`Invalid --${name}: ${raw} (expected integer >= ${min})`);
  }
  return n;
}

function main(argv = process.argv.slice(2), cwd = ROOT, print = console.log) {
  const { values } = parseArgs({
    args: argv,
    options: {
      base: { type: 'string', default: 'origin/main' },
      files: { type: 'string', multiple: true },
      'max-checks': { type: 'string' },
      'budget-sec': { type: 'string' },
      jobs: { type: 'string' },
      'committed-only': { type: 'boolean', default: false },
      'diff-commit': { type: 'string' },
      json: { type: 'boolean', default: false },
    },
  });

  const maxChecks = parseIntOpt(values['max-checks'], 'max-checks', DEFAULT_MAX_CHECKS, 1);
  const budgetSec = parseIntOpt(values['budget-sec'], 'budget-sec', DEFAULT_BUDGET_SEC, 0);
  const jobs = parseIntOpt(values.jobs, 'jobs', DEFAULT_JOBS, 1);

  let files = [];
  let diffText = '';
  if (values['diff-commit']) {
    const gitRes = getGitChanges({ diffCommit: values['diff-commit'], cwd });
    files = gitRes.files;
    diffText = gitRes.diffText;
    if (values.files && values.files.length) {
      files = values.files.flatMap(s => s.split(',')).map(s => s.trim()).filter(Boolean);
    }
  } else if (values.files && values.files.length) {
    files = values.files.flatMap(s => s.split(',')).map(s => s.trim()).filter(Boolean);
  } else {
    const gitRes = getGitChanges({
      base: values.base,
      committedOnly: values['committed-only'],
      cwd,
    });
    files = gitRes.files;
    diffText = gitRes.diffText;
  }

  const result = selectLocalChecks({
    files,
    diffText,
    maxChecks,
    budgetSec,
    jobs,
  });

  if (values.json) print(JSON.stringify(result, null, 2));
  else print(formatSummary(result));
  return result;
}

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (err) {
    console.error('FAIL: ' + (err && err.message ? err.message : String(err)));
    process.exitCode = 1;
  }
}

module.exports = {
  ROOT,
  GODOT_DIR,
  DEFAULT_MAX_CHECKS,
  DEFAULT_BUDGET_SEC,
  DEFAULT_REQUIRED_SINGLE_CAP_SEC,
  DEFAULT_JOBS,
  INVARIANT_ANCHORS,
  parseHeadlessChecks,
  parseCheckTimes,
  buildIndex,
  extractDiffSignals,
  getGitChanges,
  selectLocalChecks,
  formatSummary,
  main,
};
