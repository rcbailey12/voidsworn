'use strict';
// Issue 4085 (Wave 1C): standing guard verifying:
//   1. Automated Godot test scripts (godot/**/test/*.gd) do not hardcode writes into Ryan's
//      real user:// save/options paths outside throwaway profiles.
//   2. Automated PC job scripts and test helpers do not enable un-isolated PC_REAL_PROFILE=1
//      or write directly into %APPDATA%/Godot/app_userdata/Voidsworn.
//   3. Throwaway profile guards remain intact in throwaway_profile.gd, godot_check_profile.js,
//      opus_job_head.bat, and prepush_check.js.
//   4. Wrapper pin provenance (opus_job_head.bat / opus_job_head.ps1) stamps and verifies
//      PC_PREPARED_TOOLS_VERSION + target 40-hex game SHA without silently drifting to latest.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const inputs = require('./sparse_check_inputs')(ROOT);

const PROTECTED_USER_FILES = [
  'voidsworn_campaign.json',
  'voidsworn_campaign.json.bak',
  'voidsworn_campaign.json.tmp',
  'voidsworn_campaign.pre_wave3.json',
  'battle_opts.json',
  'board_look.cfg',
  'settings.json',
  'settings.json.bak',
  'campaign_map.json',
  'voidsworn_career.json',
  'career.json',
  'voidsworn_round.json',
  'round_save.json',
];

const PROTECTED_USER_RE = new RegExp(
  'user://(?:' + PROTECTED_USER_FILES.map(f => f.replace(/\./g, '\\.')).join('|') + ')(?=["\'\\s,;)])',
  'i'
);

function stripGdComments(line) {
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '\\' && (inSingle || inDouble)) { i++; continue; }
    if (ch === "'" && !inDouble) inSingle = !inSingle;
    else if (ch === '"' && !inSingle) inDouble = !inDouble;
    else if (ch === '#' && !inSingle && !inDouble) return line.slice(0, i);
  }
  return line;
}

// Pre-existing tracked Godot tests that create a private non-save user:// scratch dir under
// throwaway test profiles via DirAccess.make_dir_recursive_absolute(var). Never exempts save/options
// writes, image saves, or hardcoded app_userdata paths; new tests must use OS.get_temp_dir() or args.
const LEGACY_USER_SCRATCH_DIR_ALLOW = new Set([
  'godot/campaign/test/map_readonly_test.gd',
  'godot/fx/test/battle_deaths_2336_check.gd',
  'godot/fx/test/glasswright_weapon_check.gd',
  'godot/fx/test/quit_retired_2336_check.gd',
  'godot/fx/test/shield_cache_check.gd',
  'godot/main/test/exit_after_leave_3107_check.gd',
  'godot/render/test/hull_age_check.gd',
  'godot/render/test/shadow_floor_probe.gd',
  'godot/story/test/career_shots.gd',
  'godot/ui/campaign/test/campaign_map_3633_check.gd',
  'godot/ui/campaign/test/campaign_map_polish_3614_check.gd',
  'godot/ui/campaign/test/map_token_hull_faction_3755_check.gd',
]);

function scanGdTestScript(relPath, content) {
  const problems = [];
  const rawLines = String(content || '').split(/\r?\n/);
  const codeLines = rawLines.map(stripGdComments);
  const fullCode = codeLines.join('\n');

  // Track variable/const bindings holding protected player user:// paths or any literal user:// path.
  const protectedVars = new Set();
  const allUserVars = new Set();
  for (let i = 0; i < codeLines.length; i++) {
    const code = codeLines[i];
    if (!code.trim()) continue;

    const varBind = /\b(?:var|const)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::[^=]*)?=\s*([^#]+)/.exec(code);
    if (varBind) {
      if (PROTECTED_USER_RE.test(varBind[2])) protectedVars.add(varBind[1]);
      if (/["']user:\/\/[^"']+["']/i.test(varBind[2])) allUserVars.add(varBind[1]);
    }

    const m = PROTECTED_USER_RE.exec(code);
    if (m) {
      const target = m[0];
      const isDirectWrite =
        /FileAccess\.open\s*\([^)]*(?:WRITE|WRITE_READ|READ_WRITE)/.test(code) ||
        /\.(?:save|save_png|save_jpg|save_webp|save_exr|store_string|store_buffer)\s*\(/.test(code) ||
        /DirAccess\.(?:remove_absolute|rename_absolute|copy_absolute)\s*\(/.test(code) ||
        /\b(?:save_path|prefs_path|cfg_path|options_path)\s*=\s*["']user:\/\//i.test(code);
      if (isDirectWrite) {
        problems.push(`${relPath}:${i + 1}: hardcoded write to player user:// path ${target}`);
      }
    }

    // Indirect write through a variable bound to a protected user:// path.
    for (const v of protectedVars) {
      const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const openRe = new RegExp(`FileAccess\\.open\\s*\\(\\s*${esc}\\s*,\\s*FileAccess\\.(?:WRITE|WRITE_READ|READ_WRITE)\\b`);
      const saveRe = new RegExp(`\\.(?:save|save_png|save_jpg|save_webp|save_exr)\\s*\\(\\s*${esc}\\b`);
      const rmRe = new RegExp(`DirAccess\\.(?:remove_absolute|rename_absolute|copy_absolute)\\s*\\(\\s*${esc}\\b`);
      if (openRe.test(code) || saveRe.test(code) || rmRe.test(code)) {
        problems.push(`${relPath}:${i + 1}: indirect write to player user:// path via ${v}`);
      }
    }

    // Variable-bound image save (1st arg is user:// var, optional quality/flags) and DirAccess.make_dir*(var).
    for (const v of allUserVars) {
      const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const imgSaveVarRe = new RegExp(`\\.(?:save_png|save_jpg|save_webp|save_exr)\\s*\\(\\s*${esc}\\s*(?:,|\\))`);
      if (imgSaveVarRe.test(code)) {
        problems.push(`${relPath}:${i + 1}: variable-bound image save to literal user:// path via ${v}`);
      }
      if (!LEGACY_USER_SCRATCH_DIR_ALLOW.has(relPath)) {
        const mkdirVarRe = new RegExp(`DirAccess\\.make_dir(?:_recursive)?(?:_absolute)?\\s*\\(\\s*${esc}\\s*\\)`);
        if (mkdirVarRe.test(code)) {
          problems.push(`${relPath}:${i + 1}: variable-bound DirAccess.make_dir on literal user:// path via ${v}`);
        }
      }
    }

    // Direct literal user:// capture/scratch writes outside throwaway fixtures.
    if (/\.(?:save_png|save_jpg|save_webp|save_exr)\s*\(\s*["']user:\/\/[^"']+["']\s*(?:,|\))/i.test(code)) {
      problems.push(`${relPath}:${i + 1}: direct image save to literal user:// path`);
    }
    if (/DirAccess\.make_dir(?:_recursive)?(?:_absolute)?\s*\(\s*["']user:\/\/[^"']*["']/i.test(code)) {
      problems.push(`${relPath}:${i + 1}: direct DirAccess.make_dir on literal user:// path`);
    }

    if (relPath !== 'godot/ui/test/throwaway_profile_check.gd') {
      if (/AppData[\\/]+Roaming[\\/]+Godot[\\/]+app_userdata/i.test(code) ||
          /Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code)) {
        problems.push(`${relPath}:${i + 1}: hardcoded real Godot app_userdata path in automated test`);
      }
    }
  }

  // Multiline FileAccess.open(...) / save(...) / DirAccess.make_dir_recursive(...) across line breaks.
  const multiOpenRe = /FileAccess\.open\s*\(\s*["'](user:\/\/[^"']+)["']\s*,\s*FileAccess\.(?:WRITE|WRITE_READ|READ_WRITE)\b/gis;
  let mm;
  while ((mm = multiOpenRe.exec(fullCode)) !== null) {
    if (PROTECTED_USER_RE.test(mm[1] + '"') && mm[0].includes('\n')) {
      const lineNo = fullCode.slice(0, mm.index).split('\n').length;
      problems.push(`${relPath}:${lineNo}: multiline write to player user:// path ${mm[1]}`);
    }
  }
  const multiSaveRe = /\.(?:save|save_png|save_jpg|save_webp|save_exr)\s*\(\s*["'](user:\/\/[^"']+)["']\s*(?:,|\))/gis;
  while ((mm = multiSaveRe.exec(fullCode)) !== null) {
    if (mm[0].includes('\n') && (PROTECTED_USER_RE.test(mm[1] + '"') || /\.(?:save_png|save_jpg|save_webp|save_exr)\s*\(/i.test(mm[0]))) {
      const lineNo = fullCode.slice(0, mm.index).split('\n').length;
      problems.push(`${relPath}:${lineNo}: multiline save to literal user:// path ${mm[1]}`);
    }
  }
  const multiMkdirRe = /DirAccess\.make_dir(?:_recursive)?(?:_absolute)?\s*\(\s*["'](user:\/\/[^"']*)["']\s*\)/gis;
  while ((mm = multiMkdirRe.exec(fullCode)) !== null) {
    if (mm[0].includes('\n')) {
      const lineNo = fullCode.slice(0, mm.index).split('\n').length;
      problems.push(`${relPath}:${lineNo}: multiline DirAccess.make_dir on literal user:// path ${mm[1]}`);
    }
  }
  // Multiline variable-bound protected writes and variable-bound user:// image saves / mkdir.
  for (const v of protectedVars) {
    const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const multiVarOpen = new RegExp(`FileAccess\\.open\\s*\\(\\s*${esc}\\s*,\\s*FileAccess\\.(?:WRITE|WRITE_READ|READ_WRITE)\\b`, 'gs');
    while ((mm = multiVarOpen.exec(fullCode)) !== null) {
      if (mm[0].includes('\n')) {
        const lineNo = fullCode.slice(0, mm.index).split('\n').length;
        problems.push(`${relPath}:${lineNo}: multiline indirect write to player user:// path via ${v}`);
      }
    }
    const multiVarSave = new RegExp(`\\.(?:save|save_png|save_jpg|save_webp|save_exr)\\s*\\(\\s*${esc}\\s*(?:,|\\))`, 'gs');
    while ((mm = multiVarSave.exec(fullCode)) !== null) {
      if (mm[0].includes('\n')) {
        const lineNo = fullCode.slice(0, mm.index).split('\n').length;
        problems.push(`${relPath}:${lineNo}: multiline indirect save to player user:// path via ${v}`);
      }
    }
  }
  for (const v of allUserVars) {
    const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const multiImgVarSave = new RegExp(`\\.(?:save_png|save_jpg|save_webp|save_exr)\\s*\\(\\s*${esc}\\s*(?:,|\\))`, 'gs');
    while ((mm = multiImgVarSave.exec(fullCode)) !== null) {
      if (mm[0].includes('\n')) {
        const lineNo = fullCode.slice(0, mm.index).split('\n').length;
        problems.push(`${relPath}:${lineNo}: multiline variable-bound image save to literal user:// path via ${v}`);
      }
    }
    if (!LEGACY_USER_SCRATCH_DIR_ALLOW.has(relPath)) {
      const multiMkdirVar = new RegExp(`DirAccess\\.make_dir(?:_recursive)?(?:_absolute)?\\s*\\(\\s*${esc}\\s*\\)`, 'gs');
      while ((mm = multiMkdirVar.exec(fullCode)) !== null) {
        if (mm[0].includes('\n')) {
          const lineNo = fullCode.slice(0, mm.index).split('\n').length;
          problems.push(`${relPath}:${lineNo}: multiline variable-bound DirAccess.make_dir on literal user:// path via ${v}`);
        }
      }
    }
  }
  return problems;
}

const PROFILE_SELFTEST_ALLOW = new Set([
  'contrib/opus/tools/godot_profile_tests.js',
  'contrib/opus/tools/first10min_3878_tests.ps1',
  'contrib/opus/tools/publish_station_tests.js',
  'contrib/opus/tools/userdata_guard_4085_tests.js',
  'tools/pc/runner_profile_selftest.ps1',
  'tools/pc/runner_selftest.js',
]);

const INTERACTIVE_PLAYER_ALLOW = new Set([
  'tools/pc/play.bat',
  'tools/pc/play_godot.bat',
  'tools/pc/play_godot_safe.bat',
  'tools/pc/Play_Voidsworn.bat',
  'tools/pc/Play_Voidsworn_Safe.bat',
  'tools/pc/run_timeout.ps1',
  'tools/pc/tmo.bat',
  // Legacy wrappers whose delegated callee/subroutine sets fresh APPDATA before engine launch:
  'tools/pc/jobs/player_path.bat',
  'tools/pc/jobs/performance_1780.bat',
]);

function stripJsBlockComments(text) {
  return String(text || '').replace(/\/\*[\s\S]*?\*\//g, m => m.replace(/[^\r\n]/g, ' '));
}

function stripPsBlockComments(text) {
  return String(text || '').replace(/<#[\s\S]*?#>/g, m => m.replace(/[^\r\n]/g, ' '));
}

function stripHelperLineComment(raw, isBat, isPs) {
  if (isBat) {
    if (/^\s*@?(?:rem(?:\s|$)|::)/i.test(raw)) return '';
    return raw;
  }
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (ch === '\\' && !isPs && (inSingle || inDouble)) { i++; continue; }
    if (ch === '`' && isPs && inDouble) { i++; continue; }
    if (ch === "'" && !inDouble) inSingle = !inSingle;
    else if (ch === '"' && !inSingle) inDouble = !inDouble;
    else if (isPs && ch === '#' && !inSingle && !inDouble) return raw.slice(0, i);
    else if (!isPs && ch === '/' && raw[i + 1] === '/' && !inSingle && !inDouble) return raw.slice(0, i);
  }
  return raw;
}

function rhsRestoresRealAppData(rhs, realAppDataAliases) {
  if (/\$env:APPDATA\b/i.test(rhs) || /%APPDATA%/i.test(rhs) ||
      /GetFolderPath\s*\(\s*['"]ApplicationData['"]\s*\)/i.test(rhs) ||
      /GetEnvironmentVariable\s*\(\s*['"]APPDATA['"]\s*\)/i.test(rhs)) {
    return true;
  }
  for (const alias of realAppDataAliases) {
    const esc = alias.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    if (new RegExp(`(?:^|[^A-Za-z0-9_])${esc}(?:$|[^A-Za-z0-9_])`, 'i').test(rhs)) return true;
  }
  return false;
}

function classifyAppDataAssignment(code, recentLines, realAppDataAliases) {
  const batSet = /\bset\s+"?APPDATA=([^"\r\n]+)/i.exec(code);
  if (batSet) {
    if (rhsRestoresRealAppData(batSet[1], realAppDataAliases)) return 'restore';
    if (/(?:profile|temp|tmp|row|out|scratch)/i.test(batSet[1])) return 'isolate';
  }
  const psSet = /\$env:APPDATA\s*=\s*(.+)$/i.exec(code);
  if (psSet) {
    const rhs = psSet[1].trim();
    if (!rhs || rhsRestoresRealAppData(rhs, realAppDataAliases)) return 'restore';
    return 'isolate';
  }
  if (/APPDATA\s*:\s*(?:profile|tmp|temp|dir)/i.test(code)) return 'isolate';
  if (/player_path_1119[\\/]run\.ps1/i.test(code)) return 'isolate';
  const window = recentLines.slice(-3).join('\n') + '\n' + code;
  if (/SetEnvironmentVariable\s*\(/i.test(code) && /['"]APPDATA['"]/.test(window)) {
    if (rhsRestoresRealAppData(code, realAppDataAliases)) return 'restore';
    return 'isolate';
  }
  return '';
}

function scanPcHelper(relPath, content) {
  if (PROFILE_SELFTEST_ALLOW.has(relPath) || INTERACTIVE_PLAYER_ALLOW.has(relPath)) return [];
  const problems = [];
  const isBat = /\.bat$/i.test(relPath);
  const isPs = /\.ps1$/i.test(relPath);
  const isJs = /\.js$/i.test(relPath);
  const normalized = isJs ? stripJsBlockComments(content) : (isPs ? stripPsBlockComments(content) : String(content || ''));
  const lines = normalized.split(/\r?\n/);

  let topIsolated = false;
  let scopeIsolated = false;
  let inFunction = false;
  let braceDepth = 0;
  const recentLines = [];
  const userDataVars = new Set();
  const realAppDataAliases = new Set();

  for (let i = 0; i < lines.length; i++) {
    const code = stripHelperLineComment(lines[i], isBat, isPs);
    if (!code.trim()) continue;

    // Reset per-function isolation scope at top-level function boundaries in PS/JS.
    if (!isBat && braceDepth === 0 && /^\s*(?:async\s+)?function\b/i.test(code)) {
      inFunction = true;
      scopeIsolated = topIsolated;
    }
    const lineInFunction = inFunction;

    // Track variables saving the real APPDATA value BEFORE it is isolated (e.g. $orig = $env:APPDATA).
    if (!scopeIsolated) {
      const psAlias = /(\$[A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$/.exec(code);
      if (psAlias && psAlias[1].toLowerCase() !== '$env:appdata' &&
          rhsRestoresRealAppData(psAlias[2], realAppDataAliases)) {
        realAppDataAliases.add(psAlias[1]);
      }
      const batAlias = /\bset\s+"?([A-Za-z_][A-Za-z0-9_]*)=([^"\r\n]+)/i.exec(code);
      if (batAlias && batAlias[1].toLowerCase() !== 'appdata' &&
          rhsRestoresRealAppData(batAlias[2], realAppDataAliases)) {
        realAppDataAliases.add('%' + batAlias[1] + '%');
      }
    }

    const appDataAction = classifyAppDataAssignment(code, recentLines, realAppDataAliases);
    if (appDataAction === 'isolate') {
      scopeIsolated = true;
      if (!lineInFunction) topIsolated = true;
    } else if (appDataAction === 'restore') {
      scopeIsolated = false;
      if (!lineInFunction) topIsolated = false;
    }

    if (!isBat) {
      for (const ch of code) {
        if (ch === '{') braceDepth++;
        else if (ch === '}' && braceDepth > 0) braceDepth--;
      }
    }

    // Track variables assigned a Godot\app_userdata\Voidsworn path (PowerShell, JS, or batch).
    if (/Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code)) {
      const psVar = /(\$[A-Za-z_][A-Za-z0-9_]*)\s*=/.exec(code);
      if (psVar) userDataVars.add(psVar[1]);
      const jsVar = /\b(?:const|let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*=/.exec(code);
      if (jsVar) userDataVars.add(jsVar[1]);
      const batVar = /\bset\s+"?([A-Za-z_][A-Za-z0-9_]*)=/i.exec(code);
      if (batVar) userDataVars.add('%' + batVar[1] + '%');
    }

    // Require APPDATA isolation BEFORE enabling PC_REAL_PROFILE=1 in the current scope.
    if (/(?:set\s+"?PC_REAL_PROFILE\s*=\s*(?:1|true)\b|\$env:PC_REAL_PROFILE\s*=\s*['"]?(?:1|true)['"]?|PC_REAL_PROFILE\s*:\s*['"](?:1|true)['"])/i.test(code)) {
      if (!scopeIsolated) {
        problems.push(`${relPath}:${i + 1}: enables PC_REAL_PROFILE=1 without effective prior APPDATA isolation in scope`);
      }
    }

    const hasWriteOp =
      /(?:WriteAllText|WriteAllBytes|WriteAllLines|Set-Content|Add-Content|Out-File|New-Item|Copy-Item|Move-Item|Remove-Item|CreateDirectory|writeFileSync|appendFileSync|createWriteStream|rmSync|unlinkSync)\b/i.test(code);

    // Direct writes into real Godot app_userdata/Voidsworn.
    if (/Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code) && !scopeIsolated) {
      const writesIt = hasWriteOp ||
        /(?:^|[^-])>>?\s*["']?[^"'\r\n]*app_userdata[\\/]+Voidsworn/i.test(code);
      if (writesIt) {
        problems.push(`${relPath}:${i + 1}: direct write into real Godot app_userdata/Voidsworn path`);
      }
    }

    // Indirect writes through a variable bound to Godot app_userdata/Voidsworn.
    if (!scopeIsolated && userDataVars.size > 0) {
      for (const v of userDataVars) {
        const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        const usesVar = new RegExp(`(?:^|[^A-Za-z0-9_])${esc}(?:$|[^A-Za-z0-9_])`).test(code);
        const redirectsToVar = new RegExp(`(?:^|[^-])>>?\\s*["']?[^"'\\r\\n]*${esc}`).test(code);
        if (usesVar && (hasWriteOp || redirectsToVar)) {
          problems.push(`${relPath}:${i + 1}: indirect write into real Godot app_userdata/Voidsworn via ${v}`);
        }
      }
    }

    if (!isBat && inFunction && braceDepth === 0 && code.includes('}')) {
      inFunction = false;
      scopeIsolated = topIsolated;
    }

    recentLines.push(code);
  }
  return problems;
}

function trackedFiles() {
  const r = spawnSync('git', ['ls-files', '-z'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, windowsHide: true });
  assert.equal(r.status, 0, 'git ls-files failed: ' + (r.stderr || ''));
  return r.stdout.split('\0').filter(Boolean);
}

function readTracked(rel) {
  const full = path.join(ROOT, rel);
  return fs.existsSync(full) ? fs.readFileSync(full, 'utf8') : inputs.read(full);
}

// 1. Self-test negative & positive fixtures so the guards are proven to fire.
{
  const badGd = [
    ['direct campaign write', 'var f := FileAccess.open("user://voidsworn_campaign.json", FileAccess.WRITE)'],
    ['battle_opts assignment', 'opts.save_path = "user://battle_opts.json"'],
    ['campaign_map prefs assignment', 'UI.prefs_path = "user://campaign_map.json"'],
    ['board_look config save', 'cfg.save("user://board_look.cfg")'],
    ['settings write', 'var f := FileAccess.open("user://settings.json", FileAccess.READ_WRITE)'],
    ['hardcoded real app_userdata', 'var p := "C:/Users/r/AppData/Roaming/Godot/app_userdata/Voidsworn/battle_opts.json"'],
    ['direct user:// capture png', 'img.save_png("user://capture.png")'],
    ['direct user:// make_dir_recursive', 'DirAccess.make_dir_recursive("user://scratch_out")'],
    ['multiline campaign write', 'var f := FileAccess.open(\n  "user://voidsworn_campaign.json",\n  FileAccess.WRITE\n)'],
    ['variable-bound campaign write', 'var p := "user://voidsworn_campaign.json"\nvar f := FileAccess.open(p, FileAccess.WRITE)'],
    ['variable-bound user:// capture png', 'var p := "user://capture.png"\nimg.save_png(p)'],
    ['variable-bound user:// save_jpg with quality', 'var p := "user://capture.jpg"\nimg.save_jpg(p, 0.9)'],
    ['direct user:// save_webp with options', 'img.save_webp("user://capture.webp", true, 0.8)'],
    ['variable-bound user:// save_exr', 'var p := "user://frame.exr"\nimg.save_exr(p, false)'],
    ['variable-bound DirAccess.make_dir_recursive', 'var d := "user://scratch"\nDirAccess.make_dir_recursive(d)'],
    ['variable-bound DirAccess.make_dir_recursive_absolute', 'var d := "user://scratch"\nDirAccess.make_dir_recursive_absolute(d)'],
    ['multiline variable-bound DirAccess.make_dir_recursive_absolute', 'var d := "user://scratch"\nDirAccess.make_dir_recursive_absolute(\n  d\n)'],
    ['variable-bound DirAccess.make_dir_absolute', 'var d := "user://scratch"\nDirAccess.make_dir_absolute(d)'],
    ['direct user:// make_dir_absolute', 'DirAccess.make_dir_absolute("user://scratch_out")'],
    ['multiline DirAccess.make_dir_recursive', 'DirAccess.make_dir_recursive(\n  "user://scratch_out"\n)'],
    ['multiline variable-bound settings write', 'var cfg_p := "user://settings.json"\nvar f := FileAccess.open(\n  cfg_p,\n  FileAccess.WRITE\n)'],
  ];
  for (const [label, snippet] of badGd) {
    const errs = scanGdTestScript('godot/rules/test/fake_test.gd', snippet + '\n');
    assert(errs.length > 0, 'GDScript guard failed to catch: ' + label);
  }
  const cleanGd = [
    '# comment mentioning user://voidsworn_campaign.json',
    'const DIR := "user://my_isolated_test_fixture"',
    'C.save_path = "user://my_test_save.json"',
    'if FileAccess.file_exists("user://settings.json"): pass',
    'var key := SaveRename.pending_key("user://voidsworn_campaign.json")',
  ].join('\n') + '\n';
  assert.deepEqual(scanGdTestScript('godot/rules/test/clean_test.gd', cleanGd), []);

  assert(scanPcHelper('tools/pc/jobs/bad_job.bat', '@echo off\r\nset "PC_REAL_PROFILE=1"\r\n').length > 0,
    'PC helper guard must catch un-isolated PC_REAL_PROFILE=1');
  assert(scanPcHelper('tools/pc/bad_commented.ps1', "# $env:APPDATA = 'C:\\tmp\\prof'\n$env:PC_REAL_PROFILE = '1'\n").length > 0,
    'PC helper guard must reject commented-out APPDATA isolation');
  assert(scanPcHelper('tools/pc/bad_block_comment.ps1', "<#\n$env:APPDATA = 'C:\\tmp\\prof'\n#>\n$env:PC_REAL_PROFILE = '1'\n").length > 0,
    'PC helper guard must reject <# ... #> block-commented APPDATA isolation');
  assert(scanPcHelper('tools/pc/bad_self_assign.ps1', "$env:APPDATA = $env:APPDATA\n$env:PC_REAL_PROFILE = '1'\n").length > 0,
    'PC helper guard must reject no-op self-assignment $env:APPDATA = $env:APPDATA');
  assert(scanPcHelper('tools/pc/bad_alias_restore.ps1', "$orig = $env:APPDATA\n$env:APPDATA = 'C:\\tmp\\prof'\n$env:APPDATA = $orig\n$env:PC_REAL_PROFILE = '1'\n").length > 0,
    'PC helper guard must reject restoring real APPDATA via an alias before PC_REAL_PROFILE=1');
  assert(scanPcHelper('tools/pc/bad_new_item.ps1', "New-Item -ItemType File -Path (Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn\\bad.txt') -Force\n").length > 0,
    'PC helper guard must catch PowerShell New-Item writing directly under real app_userdata');
  assert(scanPcHelper('tools/pc/bad_other_scope.ps1', "function Other { $env:APPDATA = 'C:\\tmp\\prof' }\nfunction Real { $env:PC_REAL_PROFILE = '1' }\n").length > 0,
    'PC helper guard must reject APPDATA isolation only inside a different function scope');
  assert(scanPcHelper('tools/pc/bad_indirect.ps1', "$ud = Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn'\nSet-Content -Path (Join-Path $ud 'battle_opts.json') -Value '{}'\n").length > 0,
    'PC helper guard must catch indirect PowerShell writes into app_userdata\\Voidsworn');
  assert.deepEqual(
    scanPcHelper('tools/pc/jobs/good_isolated.bat', '@echo off\r\nset "APPDATA=%OUT%\\profile"\r\nset "PC_REAL_PROFILE=1"\r\n'),
    [],
    'PC helper guard allows PC_REAL_PROFILE=1 when APPDATA is isolated'
  );
  assert(
    scanPcHelper('tools/pc/bad_helper.ps1', "[IO.File]::WriteAllText((Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn\\battle_opts.json'), '{}')\n").length > 0,
    'PC helper guard must catch direct write to app_userdata\\Voidsworn'
  );
  assert.deepEqual(
    scanPcHelper('tools/pc/good_reader.ps1', "(Get-FileHash (Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn\\battle_opts.json')).Hash\n"),
    [],
    'PC helper guard allows read-only hashing of app_userdata\\Voidsworn'
  );
  console.log('PASS user:// guard self-test: 30 negative fixtures caught (incl. var mkdir/absolute, save_jpg/webp/exr, alias APPDATA restore, New-Item, PS block comments), clean throwaway fixtures accepted');
}

// 2. Live repo scan across all tracked godot/**/test/*.gd and PC helpers.
{
  const files = trackedFiles();
  const gdTests = files.filter(f => /^godot\/.*\/test\/.*\.gd$/i.test(f));
  const pcHelpers = files.filter(f =>
    /^tools\/pc\/.*\.(?:bat|ps1|js)$/i.test(f) ||
    /^contrib\/opus\/tools\/.*_tests\.js$/i.test(f)
  );
  assert(gdTests.length >= 20, 'expected >=20 Godot test scripts, found ' + gdTests.length);
  const failures = [];
  for (const rel of gdTests) failures.push(...scanGdTestScript(rel, readTracked(rel)));
  for (const rel of pcHelpers) failures.push(...scanPcHelper(rel, readTracked(rel)));
  assert.deepEqual(failures, [], 'user:// guard violations:\n' + failures.join('\n'));

  // Verify core throwaway-profile contracts stay wired.
  const tp = readTracked('godot/tools/throwaway_profile.gd');
  assert(tp.includes('in_watchdog_profile') && tp.includes('.voidsworn-run-owner'), 'throwaway_profile.gd guard intact');
  const gcp = readTracked('tools/pc/godot_check_profile.js');
  assert(gcp.includes('mkdtempSync') && gcp.includes('APPDATA: profile') && gcp.includes('XDG_DATA_HOME: profile'),
    'godot_check_profile.js isolates APPDATA/LOCALAPPDATA/XDG_DATA_HOME');
  const headBat = readTracked('tools/pc/jobs/opus_job_head.bat');
  assert(headBat.includes('set "PC_REAL_PROFILE="') && headBat.includes('set "PC_KEEP_GODOT_PROFILE="'),
    'opus_job_head.bat clears PC_REAL_PROFILE and PC_KEEP_GODOT_PROFILE');
  const prepush = readTracked('contrib/opus/tools/prepush_check.js');
  assert(prepush.includes('APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile'),
    'prepush_check.js isolates Godot check profiles');

  console.log(`PASS user:// repo guard: ${gdTests.length} Godot test scripts and ${pcHelpers.length} PC helpers clean, 4 throwaway-profile contracts verified`);
}

// 3. Live wrapper pin provenance tests (opus_job_head.ps1 & opus_job_head.bat).
{
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  const probe = spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { encoding: 'utf8', windowsHide: true });
  if (probe.error || probe.status !== 0) {
    if (process.env.CI) throw new Error(shell + ' is required in CI');
    console.log('SKIP wrapper provenance live fixtures: ' + shell + ' unavailable');
    process.exit(0);
  }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prov4085-'));
  try {
    const vt = path.join(tmp, 'Downloads', 'voidsworn_test');
    const live = path.join(vt, 'tools_live');
    const sha256 = file => crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex').toLowerCase();
    const put = (file, body) => {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, body);
      return file;
    };
    function installVersion(ver) {
      const pcDir = path.join(live, ver, 'pc');
      const relFiles = [
        ['tmo.bat', '@echo off\r\nrem ' + ver + '\r\n'],
        ['run_timeout.ps1', '# ' + ver + '\n'],
        ['jobs/opus_job_head.bat', fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat'))],
        ['jobs/opus_job_head.ps1', fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.ps1'))],
      ];
      const hashLines = [];
      for (const [rel, body] of relFiles) {
        const dest = put(path.join(pcDir, rel), body);
        hashLines.push(`${sha256(dest)}  ${rel.replace(/\//g, '\\')}`);
      }
      put(path.join(live, ver, 'hashes.txt'), hashLines.join('\n') + '\n');
      return pcDir;
    }

    const v1 = '111111111111';
    const v2 = '222222222222';
    const pcV1 = installVersion(v1);
    installVersion(v2);
    // current.txt points to v2 (latest), while our job pins v1.
    put(path.join(live, 'current.txt'), v2 + '\r\n');

    const psHead = path.join(pcV1, 'jobs', 'opus_job_head.ps1');
    const gameSha = '0e1414b25f3b3be4c140ab5dcabaff2e4c551050';
    const otherSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const receipt = path.join(tmp, 'wrapper_provenance.json');

    const runProv = (args, extraEnv = {}) => spawnSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', psHead, 'provenance', ...args,
    ], {
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
      env: {
        ...process.env,
        USERPROFILE: tmp,
        PC_TEST_HELPER: '1',
        PC_TEST_HELPER_VT: vt,
        PC_PREPARED_TOOLS_VERSION: '',
        ...extraEnv,
      },
    });

    // PowerShell 7 on Linux wraps long error lines with ANSI escapes and '|' gutters.
    const normPs = (r) => String((r.stdout || '') + '\n' + (r.stderr || ''))
      .replace(/\x1b\[[0-9;]*m/g, '')
      .replace(/\s*\|\s*/g, ' ')
      .replace(/\s+/g, ' ');
    assert.match(
      normPs({
        stdout: '',
        stderr: '\x1b[31;1m | \x1b[31;1mprovenance receipt primary game_sha (aaaaaaaa)\n\x1b[31;1m | \x1b[31;1mdisagrees with first checkout binding (bbbbbbbb)\x1b[0m',
      }),
      /primary game_sha .* disagrees with first checkout binding/,
      'normPs must unfold pwsh 7 ANSI + gutter wrapped lines'
    );

    // Missing PC_PREPARED_TOOLS_VERSION must fail closed and NEVER drift to current.txt (v2).
    const noPin = runProv(['stamp', receipt, gameSha, 'wave1c']);
    assert.notEqual(noPin.status, 0, 'stamp without PC_PREPARED_TOOLS_VERSION must fail');
    assert.match(normPs(noPin), /PC_PREPARED_TOOLS_VERSION is not set/);
    assert(!fs.existsSync(receipt), 'failed stamp must not write receipt');

    // Non-40-hex or empty game SHA must fail closed on BOTH stamp and init!
    const badSha = runProv(['stamp', receipt, 'shortsha', 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(badSha.status, 0, 'stamp with non-40-hex game SHA must fail');

    const emptyInit = runProv(['init', receipt, '', 'job4085'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(emptyInit.status, 0, 'init with empty game_sha must fail closed');
    assert(!fs.existsSync(receipt), 'failed init must not write receipt');

    // Valid stamp with pinned v1 succeeds even though current.txt is v2.
    const stamped = runProv(['stamp', receipt, gameSha, 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(stamped.status, 0, stamped.stdout + stamped.stderr);
    assert.match(normPs(stamped), new RegExp(`provenance stamped: tools_version=${v1} game_sha=${gameSha}`));
    const doc = JSON.parse(fs.readFileSync(receipt, 'utf8'));
    assert.equal(doc.schema, 'voidsworn-wrapper-provenance-v1');
    assert.equal(doc.tools_version, v1);
    assert.equal(doc.game_sha, gameSha);
    assert.equal(doc.drift_policy, 'pinned-no-latest-fallback');

    // Verify succeeds BOTH with explicit gameSha AND with no override (requiring valid 40-hex game_sha).
    const ok = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(ok.status, 0, ok.stdout + ok.stderr);
    assert.match(normPs(ok), new RegExp(`provenance verified: tools_version=${v1} game_sha=${gameSha}`));
    const okNoOverride = runProv(['verify', receipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(okNoOverride.status, 0, okNoOverride.stdout + okNoOverride.stderr);

    // Verify MUST fail on missing or empty game_sha even when no expected SHA override is passed!
    const emptyShaReceipt = path.join(tmp, 'empty_sha_provenance.json');
    fs.writeFileSync(emptyShaReceipt, JSON.stringify({ ...doc, game_sha: '' }, null, 2) + '\n');
    const emptyVerify = runProv(['verify', emptyShaReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(emptyVerify.status, 0, 'verify without override must reject empty game_sha');
    assert.match(normPs(emptyVerify), /missing a valid 40-hex game_sha/);

    const missingShaDoc = { ...doc };
    delete missingShaDoc.game_sha;
    const missingShaReceipt = path.join(tmp, 'missing_sha_provenance.json');
    fs.writeFileSync(missingShaReceipt, JSON.stringify(missingShaDoc, null, 2) + '\n');
    const missingVerify = runProv(['verify', missingShaReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(missingVerify.status, 0, 'verify without override must reject missing game_sha');
    assert.match(normPs(missingVerify), /missing a valid 40-hex game_sha/);

    // Verify FAILS if PC_PREPARED_TOOLS_VERSION drifted to latest (v2) or is unset.
    const drifted = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v2 });
    assert.notEqual(drifted.status, 0, 'verify must fail on tools version drift');
    assert.match(normPs(drifted), /tools_live version drifted/);

    const unsetVerify = runProv(['verify', receipt, gameSha]);
    assert.notEqual(unsetVerify.status, 0, 'verify without PC_PREPARED_TOOLS_VERSION must fail');

    // Verify FAILS if game SHA mismatches.
    const wrongSha = runProv(['verify', receipt, otherSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(wrongSha.status, 0, 'verify with wrong game SHA must fail');
    assert.match(normPs(wrongSha), /game_sha mismatch/);

    // Verify FAILS if a checkout binding inside checkouts[] is corrupted, duplicated, or contradicts primary game_sha.
    const badBoundDoc = { ...doc, checkouts: [{ role: 'wave1c', game_sha: gameSha }, { role: 'head', game_sha: 'not-a-sha' }] };
    const badBoundReceipt = path.join(tmp, 'bad_bound_provenance.json');
    fs.writeFileSync(badBoundReceipt, JSON.stringify(badBoundDoc, null, 2) + '\n');
    const badBoundVerify = runProv(['verify', badBoundReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(badBoundVerify.status, 0, 'verify must reject invalid checkout binding inside checkouts[]');
    assert.match(normPs(badBoundVerify), /invalid checkout binding/);

    const dupRoleDoc = { ...doc, checkouts: [{ role: 'head', game_sha: gameSha }, { role: 'head', game_sha: otherSha }] };
    const dupRoleReceipt = path.join(tmp, 'dup_role_provenance.json');
    fs.writeFileSync(dupRoleReceipt, JSON.stringify(dupRoleDoc, null, 2) + '\n');
    const dupRoleVerify = runProv(['verify', dupRoleReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(dupRoleVerify.status, 0, 'verify must reject duplicate conflicting checkout roles');
    assert.match(normPs(dupRoleVerify), /duplicate checkout role/);

    const contraDoc = { ...doc, game_sha: gameSha, checkouts: [{ role: 'wave1c', game_sha: otherSha }] };
    const contraReceipt = path.join(tmp, 'contra_provenance.json');
    fs.writeFileSync(contraReceipt, JSON.stringify(contraDoc, null, 2) + '\n');
    const contraVerify = runProv(['verify', contraReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(contraVerify.status, 0, 'verify must reject primary game_sha contradicting first checkout entry');
    assert.match(normPs(contraVerify), /primary game_sha .* disagrees with first checkout binding/);

    // Multi-checkout binding via real checkout action:
    // 1) control -> commit1, then head -> commit2 in same attempt binds BOTH roles;
    // 2) re-checking role 'head' with a different SHA FAILS CLOSED instead of silently keeping stale receipt!
    {
      const srcRepo = path.join(tmp, 'checkout-src');
      const mirrorDir = path.join(vt, 'repo-mirror.git');
      const gEnv = {
        ...process.env,
        GIT_CONFIG_NOSYSTEM: '1',
        GIT_CONFIG_GLOBAL: path.join(tmp, 'gitconfig'),
        GIT_AUTHOR_NAME: 'Fixture',
        GIT_COMMITTER_NAME: 'Fixture',
        GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
        GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
      };
      const gitDo = (args) => {
        const r = spawnSync('git', args, { env: gEnv, encoding: 'utf8', windowsHide: true });
        assert.equal(r.status, 0, 'git ' + args.join(' ') + ': ' + r.stdout + r.stderr);
        return r.stdout.trim();
      };
      gitDo(['init', '-q', '-b', 'main', srcRepo]);
      put(path.join(srcRepo, 'a.txt'), 'v1\n');
      gitDo(['-C', srcRepo, 'add', '.']);
      gitDo(['-C', srcRepo, 'commit', '-qm', 'c1']);
      const sha1 = gitDo(['-C', srcRepo, 'rev-parse', 'HEAD']);
      put(path.join(srcRepo, 'a.txt'), 'v2\n');
      gitDo(['-C', srcRepo, 'add', '.']);
      gitDo(['-C', srcRepo, 'commit', '-qm', 'c2']);
      const sha2 = gitDo(['-C', srcRepo, 'rev-parse', 'HEAD']);
      gitDo(['clone', '-q', '--bare', srcRepo, mirrorDir]);

      const attemptDir = path.join(vt, 'job4085_multi', 'out_1');
      fs.mkdirSync(attemptDir, { recursive: true });
      const repoPsHead = path.join(ROOT, 'tools/pc/jobs/opus_job_head.ps1');
      const runHead = (args, extraEnv = {}) => spawnSync(shell, [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', repoPsHead, ...args,
      ], {
        encoding: 'utf8',
        windowsHide: true,
        timeout: 45000,
        env: {
          ...gEnv,
          USERPROFILE: tmp,
          PC_TEST_HELPER: '1',
          PC_TEST_HELPER_VT: vt,
          PC_TEST_SOURCE: srcRepo,
          PC_PREPARED_TOOLS_VERSION: v1,
          ...extraEnv,
        },
      });

      const ck1 = runHead(['checkout', attemptDir, 'control', sha1]);
      assert.equal(ck1.status, 0, ck1.stdout + ck1.stderr);
      const ck2 = runHead(['checkout', attemptDir, 'head', sha2]);
      assert.equal(ck2.status, 0, ck2.stdout + ck2.stderr);

      const attReceipt = path.join(attemptDir, 'tools_provenance.json');
      const attDoc = JSON.parse(fs.readFileSync(attReceipt, 'utf8'));
      assert.equal(attDoc.game_sha, sha1);
      assert.equal(attDoc.checkouts.length, 2, JSON.stringify(attDoc));
      assert.equal(attDoc.checkouts[0].role, 'control');
      assert.equal(attDoc.checkouts[0].game_sha, sha1);
      assert.equal(attDoc.checkouts[1].role, 'head');
      assert.equal(attDoc.checkouts[1].game_sha, sha2);

      // Verify succeeds for overall receipt AND for each role individually (including uppercase hex normalization), and fails on wrong SHA for a role!
      assert.equal(runProv(['verify', attReceipt], { PC_PREPARED_TOOLS_VERSION: v1 }).status, 0);
      assert.equal(runProv(['verify', attReceipt, sha1, 'control'], { PC_PREPARED_TOOLS_VERSION: v1 }).status, 0);
      assert.equal(runProv(['verify', attReceipt, sha2.toUpperCase(), 'head'], { PC_PREPARED_TOOLS_VERSION: v1 }).status, 0);
      const badRole = runProv(['verify', attReceipt, sha1, 'head'], { PC_PREPARED_TOOLS_VERSION: v1 });
      assert.notEqual(badRole.status, 0, 'verify must fail when role head SHA mismatches');

      // Re-binding role 'head' to a different SHA (lowercase OR uppercase) in the same attempt MUST fail in preflight BEFORE mutating checkout or checkouts.txt!
      const checkoutsFile = path.join(attemptDir, 'checkouts.txt');
      const checkoutsBefore = fs.readFileSync(checkoutsFile, 'utf8');
      fs.rmSync(path.join(attemptDir, 'head'), { recursive: true, force: true });
      const conflictCk = runHead(['checkout', attemptDir, 'head', sha1]);
      assert.notEqual(conflictCk.status, 0, 'conflicting SHA for existing checkout role must fail closed');
      assert.match(normPs(conflictCk), /provenance checkout role 'head' mismatch/);
      assert(!fs.existsSync(path.join(attemptDir, 'head')), 'rejected checkout preflight must NOT create checkout folder');
      assert.equal(fs.readFileSync(checkoutsFile, 'utf8'), checkoutsBefore, 'rejected checkout preflight must NOT mutate checkouts.txt');

      const upperConflictCk = runHead(['checkout', attemptDir, 'head', sha1.toUpperCase()]);
      assert.notEqual(upperConflictCk.status, 0, 'uppercase conflicting SHA must NOT bypass preflight');
      assert.match(normPs(upperConflictCk), /provenance checkout role 'head' mismatch/);
      assert(!fs.existsSync(path.join(attemptDir, 'head')), 'uppercase rejected checkout preflight must NOT create checkout folder');
      assert.equal(fs.readFileSync(checkoutsFile, 'utf8'), checkoutsBefore, 'uppercase rejected checkout preflight must NOT mutate checkouts.txt');

      // Shared strict validation in preflight also rejects duplicate roles or primary-SHA contradiction before checkout!
      const badAttDir = path.join(vt, 'job4085_bad_receipt', 'out_1');
      fs.mkdirSync(badAttDir, { recursive: true });
      fs.writeFileSync(path.join(badAttDir, 'tools_provenance.json'), JSON.stringify({
        ...attDoc,
        game_sha: sha1,
        checkouts: [{ role: 'control', game_sha: sha2 }],
      }, null, 2) + '\n');
      const contraCk = runHead(['checkout', badAttDir, 'head', sha2]);
      assert.notEqual(contraCk.status, 0, 'preflight must reject receipt whose primary game_sha contradicts first checkout');
      assert.match(normPs(contraCk), /primary game_sha .* disagrees with first checkout binding/);
      assert(!fs.existsSync(path.join(badAttDir, 'head')), 'preflight rejection must not create checkout folder');
      assert(!fs.existsSync(path.join(badAttDir, 'checkouts.txt')), 'preflight rejection must not write checkouts.txt');
    }

    // Verify FAILS if a hashed tools file is tampered after stamping.
    put(path.join(pcV1, 'tmo.bat'), '@echo off\r\nrem tampered\r\n');
    const tampered = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(tampered.status, 0, 'verify must catch tampered tools_live file');
    assert.match(normPs(tampered), /hashed tools file mismatch/);

    // Windows batch wrapper checks: traversal, command injection (& and quote), and OJ_REQUIRE_PREPARED_TOOLS=1.
    if (process.platform === 'win32') {
      const batV2 = path.join(live, v2, 'pc', 'jobs', 'opus_job_head.bat');
      for (const badVer of ['..\\evil', 'a&echo INJECTED_4085', '"quote']) {
        const res = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" provenance verify "${receipt}""`], {
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: badVer },
        });
        assert.notEqual(res.status, 0, `bad PC_PREPARED_TOOLS_VERSION ${badVer} must fail: ` + res.stdout + res.stderr);
        assert(!res.stdout.includes('INJECTED_4085'), `cmd injection executed for ${badVer}: ` + res.stdout);
        assert.match(normPs(res), /invalid PC_PREPARED_TOOLS_VERSION/, `missing refusal for ${badVer}`);
      }

      const reqPin = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" init job4085 4085 godot"`], {
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: '', OJ_REQUIRE_PREPARED_TOOLS: '1' },
      });
      assert.equal(reqPin.status, 2, reqPin.stdout + reqPin.stderr);
      assert.match(normPs(reqPin), /PC_PREPARED_TOOLS_VERSION is required/);
    }

    console.log('PASS wrapper provenance: stamp/init 40-hex game_sha binding, verify (with and without override), no-drift policy, hash tamper detection, and cmd-injection-safe batch guards verified');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log('PASS userdata_guard_4085_tests: all user:// write guards and wrapper provenance checks passed');
