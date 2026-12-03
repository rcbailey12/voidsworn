'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

// Standalone Node checks can also run outside a lane. Never use the caller's game profile.
function runHeadlessCheck(godot, args, options) {
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-godot-check-'));
  try {
    const env = Object.fromEntries(Object.entries(options.env || process.env)
      .filter(([key]) => !/^(?:APPDATA|LOCALAPPDATA|XDG_DATA_HOME)$/i.test(key)));
    return spawnSync(godot, ['--headless', '--log-file', path.join(profile, 'godot.log'), ...args], {
      ...options, env: { ...env, APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile },
    });
  } finally {
    fs.rmSync(profile, { recursive: true, force: true, maxRetries: 3 });
  }
}

module.exports = { runHeadlessCheck };
