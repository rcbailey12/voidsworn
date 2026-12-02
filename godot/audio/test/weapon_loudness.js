// Headless dry cue audit for issue 2465. Set FFMPEG_EXE if ffmpeg is not on PATH.
// Set GODOT_EXE to the Godot console binary if it is not in the PC bundle.
// node godot/audio/test/weapon_loudness.js [--write-mix] [--report contrib/codex/issue-2465/loudness.md]
"use strict";

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const audio = path.resolve(__dirname, "..");
const cuePath = path.join(audio, "cues.json");
const cueText = fs.readFileSync(cuePath, "utf8");
const cues = JSON.parse(cueText);
const clipIndex = JSON.parse(fs.readFileSync(path.join(audio, "clips/index.json"), "utf8"));
const sfx = fs.readFileSync(path.join(audio, "sfx.gd"), "utf8");
const reprise = JSON.parse(sfx.match(/^const TAKE_REPRISE_RATES := (.+)$/m)[1]);
const busGain = JSON.parse(sfx.match(/^const BUSES := (.+)$/m)[1]);
const sfxGain = 0.62 * 0.8 ** 1.6 * 10 ** (2 / 20); // set_volume(0.8), Effects 1.0, no duck
const sr = 48000;
const windowFrames = sr * 0.25;
const peakCeiling = -1;
const ffmpeg = process.env.FFMPEG_EXE || "ffmpeg";
const bundle = path.join(os.homedir(), "Downloads", "voidsworn_test", "godot", "Godot_v4.7.2-stable_win64_console.exe");
const godot = process.env.GODOT_EXE || (fs.existsSync(bundle) ? bundle : "godot");
const write = process.argv.includes("--write-mix");
const reportAt = process.argv.indexOf("--report");
const decodeCache = new Map();
const meterCache = new Map();
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "weapon-loudness-"));
const [rawIn, rawOut, meterLog, planOut, godotLog] = ["input.f32", "output.f32", "meter.txt", "plan.json", "godot.txt"].map(f => path.join(scratch, f));
process.on("exit", () => {
  for (const file of [rawIn, rawOut, meterLog, planOut, godotLog]) if (fs.existsSync(file)) fs.unlinkSync(file);
  fs.rmdirSync(scratch);
});

function readPlan() {
  const fd = fs.openSync(meterLog, "w");
  let run;
  try {
    run = spawnSync(godot, ["--headless", "--path", path.dirname(audio), "--log-file", godotLog,
      "--script", "res://fx/test/weapon_weight_check.gd", "--", "--mix-plan", planOut],
    { stdio: ["ignore", fd, fd], windowsHide: true, timeout: 20000 });
  } finally { fs.closeSync(fd); }
  const log = fs.readFileSync(meterLog, "utf8");
  // This local-only check has no TLS dependency. The Windows sandbox can block the OS store.
  const errors = log.replace(/^ERROR: Failed to read the root certificate store\./m, "");
  if (run.error || run.status !== 0 || /ERROR:/.test(errors) || !log.includes("WEAPON WEIGHT CHECK PASS")) {
    throw new Error(run.error || log);
  }
  return JSON.parse(fs.readFileSync(planOut, "utf8"));
}

const mixPlan = readPlan();

function ff(args, input) {
  // The Windows PC runner lets child processes inherit file handles, not anonymous pipes.
  fs.writeFileSync(rawIn, input ?? "");
  const stdio = [fs.openSync(rawIn, "r"), fs.openSync(rawOut, "w"), fs.openSync(meterLog, "w")];
  let p;
  try {
    p = spawnSync(ffmpeg, ["-hide_banner", "-nostats", "-filter_threads", "1", "-threads", "1", ...args], { stdio, windowsHide: true });
  } finally {
    stdio.forEach(fd => fs.closeSync(fd));
  }
  const stderr = fs.readFileSync(meterLog, "utf8");
  if (p.error || p.status !== 0) throw new Error(p.error || stderr || `FFmpeg exited with ${p.signal ?? p.status}`);
  return { stdout: fs.readFileSync(rawOut), stderr };
}

function decode(file) {
  if (!decodeCache.has(file)) {
    const bytes = ff(["-v", "error", "-i", path.join(audio, file),
      "-f", "f32le", "-ac", "1", "-ar", String(sr), "-"]).stdout;
    decodeCache.set(file, new Float32Array(bytes.buffer, bytes.byteOffset, bytes.length / 4));
  }
  return decodeCache.get(file);
}

function catalogLayers(cue) {
  const layers = cue.layers.filter(l => l.s).map(l => {
    const files = clipIndex[l.s];
    if (!files?.length) throw new Error(`Missing clip set ${l.s}`);
    return { ...l, pj: l.pj ?? cue.spj, files: files.map(f => `clips/${f}`) };
  });
  const synth = cue.layers.find(l => l.syn);
  if (cue.synth.length && (!layers.length || synth)) {
    layers.push({ g: layers.length ? synth.g : 1, r: 1, d: 0, pj: cue.pj,
      files: cue.synth.map(f => `synth/${f}`) });
  }
  return layers;
}

function route(cue, variant) {
  if (!variant) return catalogLayers(cue);
  const own = catalogLayers({ ...cue, ...variant });
  return variant.replace ? own : [...catalogLayers(cue), ...own];
}

function writeMix() {
  // Keep unrelated cue text intact and keep each take row on one line.
  const text = cueText.replace(/^ "([^"]+)": \{[\s\S]*?^ \}(?=,?$)/gm, (block, name) => {
    if (!mixPlan.routes[name]) return block;
    const clean = block.replace(/,\n  "take_gain_db": \{[\s\S]*?\n  \}(?=\n \}$)/, "");
    const rows = Object.entries(cues[name].take_gain_db).map(([id, bands]) => {
      const bandRows = Object.entries(bands).map(([band, gains]) => `    "${band}": [${gains.join(", ")}]`);
      return `   ${JSON.stringify(id)}: {\n${bandRows.join(",\n")}\n   }`;
    });
    return clean.replace(/\n \}$/, `,\n  "take_gain_db": {\n${rows.join(",\n")}\n  }\n }`);
  });
  if (JSON.stringify(JSON.parse(text)) !== JSON.stringify(cues)) throw new Error("Cue trim write did not round trip");
  fs.writeFileSync(cuePath, text);
}

function render(layers, gain, duration, take, pitch, shape) {
  if (shape?.body > 0) {
    const g = Math.max(...layers.map(l => l.g)) * shape.body;
    layers = [...layers, { files: clipIndex[mixPlan.body_set].map(f => `clips/${f}`), g,
      r: mixPlan.body_rate, d: mixPlan.body_delay, pj: 0, span: shape.duration }];
  }
  const plan = layers.map(l => {
    const file = l.files[take % l.files.length];
    const rate = Math.max(0.25, l.r * reprise[Math.floor(take / l.files.length) % reprise.length] * (1 + pitch * l.pj));
    return { file, rate, at: Math.round(l.d * sr), g: l.g * gain, span: l.span ?? 0 };
  });
  const key = JSON.stringify([duration, plan]);
  if (meterCache.has(key)) return meterCache.get(key);
  for (const l of plan) l.pcm = decode(l.file);
  const frames = Math.max(windowFrames, duration ? Math.ceil(sr * duration) :
    Math.max(...plan.map(l => l.at + Math.ceil(l.span ? l.span * sr : l.pcm.length / l.rate))));
  const mix = new Float32Array(frames);
  const end = duration ? Math.round(duration * sr) : frames;
  const fade = 0.06 * sr; // sfx.gd interpolates the ending envelope in dB
  for (const l of plan) {
    const stop = l.span ? Math.min(end, l.at + Math.round(l.span * sr)) : end;
    const layerFade = l.span ? mixPlan.body_fade * sr : fade;
    const fading = duration || l.span;
    const fadeDb = l.span ? -60 : -80;
    for (let i = l.at, x = 0; i < stop && x < l.pcm.length; i++, x += l.rate) {
      const k = Math.floor(x);
      const a = l.pcm[k], b = l.pcm[k + 1] ?? 0;
      const envelope = fading && i > stop - layerFade ? 10 ** (fadeDb / 20 * (1 - (stop - i) / layerFade)) : 1;
      mix[i] += (a + (b - a) * (x - k)) * l.g * envelope;
    }
  }
  // Scan every 250 ms window, including the attack. Zero-pad short transients,
  // but do not average in long release tails or charge/attack lead-ins.
  let energy = 0, maxEnergy = 0;
  for (let i = 0; i < mix.length; i++) {
    energy += mix[i] ** 2;
    if (i >= windowFrames) energy -= mix[i - windowFrames] ** 2;
    maxEnergy = Math.max(maxEnergy, energy);
  }
  const loudness = 10 * Math.log10(maxEnergy / windowFrames);
  if (!Number.isFinite(loudness) || loudness <= -70) throw new Error("Silent mix: " + key);
  const levels = { loudness, pcm: Buffer.from(mix.buffer) };
  meterCache.set(key, levels);
  return levels;
}

function meterPeaks(pending) {
  // FFmpeg's four-times oversampling catches between-sample peaks. Batch a route's
  // dry takes in one process and leave silence for the filter between takes.
  if (!pending.size) return;
  const factor = 4;
  const pad = 480 * 4;
  const takes = [...pending];
  const input = Buffer.concat(takes.flatMap(take => [take.pcm, Buffer.alloc(pad)]));
  const { stdout } = ff(["-v", "error", "-f", "f32le", "-ar", String(sr), "-ac", "1", "-i", "pipe:0",
    "-af", `aresample=${sr * factor}`, "-f", "f32le", "-"], input);
  if (stdout.length !== input.length * factor) throw new Error("Oversampled peak meter lost frames");
  const up = new Float32Array(stdout.buffer, stdout.byteOffset, stdout.length / 4);
  let at = 0;
  for (const take of takes) {
    const end = at + (take.pcm.length + pad) * factor / 4;
    let peak = 0;
    while (at < end) peak = Math.max(peak, Math.abs(up[at++]));
    take.peak = 20 * Math.log10(peak);
    if (!Number.isFinite(take.peak)) throw new Error("No true peak for a dry take");
    delete take.pcm;
  }
}

const rows = [];
const comparison = {};
const fireBands = Array.from({ length: 6 }, () => []);
const shieldBreaks = [];
const shieldHits = [];
let failures = 0, total = 0, authoredTakes = 0, routes = 0, profiles = 0, worst = 0, topPeak = -Infinity;
const fmt = x => x.toFixed(1);
const rounded = db => Math.round(db * 100) / 100;

for (const [name, plan] of Object.entries(mixPlan.routes)) {
  const cue = cues[name];
  const newGains = {};
  for (const [id, variant] of [["", null], ...Object.entries(cue.variants ?? {})]) {
    const layers = route(cue, variant);
    const count = Math.max(4, ...layers.map(l => l.files.length));
    const gain = cue.g * busGain[cue.bus] * sfxGain;
    const duration = variant?.duration ?? cue.duration ?? 0;
    const policy = plan.variants[id];
    const baked = cue.take_gain_db?.[id];
    const bands = Object.keys(policy.profiles);
    if (!write && JSON.stringify(Object.keys(baked ?? {})) !== JSON.stringify(bands)) {
      throw new Error(name + ":" + id + " has stale weight bands. Run --write-mix.");
    }
    const dryBands = {};
    const pending = new Set();
    for (const [band, shape] of Object.entries(policy.profiles)) {
      dryBands[band] = Array.from({ length: count }, (_, take) => [-1, 0, 1].map(pitch => {
        const dry = render(layers, gain, duration, take, pitch, shape);
        if (dry.pcm) pending.add(dry);
        return dry;
      }));
    }
    meterPeaks(pending);
    const results = {};
    newGains[id] = {};
    for (const [band, shape] of Object.entries(policy.profiles)) {
      const gains = [], after = [];
      const { target } = shape;
      let error = 0, highPeak = -Infinity;
      const current = baked?.[band];
      if (!write && current?.length !== count) throw new Error([name, id, band].join(":") + " needs " + count + " take trims");
      for (let take = 0; take < count; take++) {
        const dry = dryBands[band][take];
        let trim = current?.[take];
        if (write) {
          const nominal = dry[1];
          trim = rounded(Math.min(target - nominal.loudness, peakCeiling - 0.2 - nominal.peak));
        }
        const measureTake = () => dry.map(x => ({ loudness: x.loudness + trim, peak: x.peak + trim }));
        let measured = measureTake();
        if (write && measured.some(x => Math.abs(x.loudness - target) > 3 || x.peak > peakCeiling)) {
          const lv = measured.map(x => x.loudness);
          const shift = Math.min(target - (Math.min(...lv) + Math.max(...lv)) / 2,
            peakCeiling - 0.1 - Math.max(...measured.map(x => x.peak)));
          trim = rounded(trim + shift);
          measured = measureTake();
        }
        const err = Math.max(...measured.map(x => Math.abs(x.loudness - target)));
        const peak = Math.max(...measured.map(x => x.peak));
        if (err > 3.00001 || peak > peakCeiling) {
          console.error("FAIL %s/%s band %s take %d: %s dB off, %s dBTP", name, id || "base", band, take + 1, fmt(err), fmt(peak));
          failures++;
        }
        error = Math.max(error, err);
        highPeak = Math.max(highPeak, peak);
        total++;
        gains.push(trim);
        after.push(measured[1].loudness);
      }
      newGains[id][band] = gains;
      profiles++;
      worst = Math.max(worst, error);
      topPeak = Math.max(topPeak, highPeak);
      results[band] = { shape, after };
      if (plan.group === "fire") fireBands[band].push(...after);
      if (plan.group === "break") shieldBreaks.push(...after);
      if (plan.group === "block") shieldHits.push(...after);
      rows.push("| " + [name + (id ? " / " + id : ""), band, fmt(target), after.map(fmt).join(", "), fmt(error), fmt(highPeak)].join(" | ") + " |");
    }
    routes++;
    authoredTakes += count;
    (comparison[id] ??= {})[name] = results[policy.reference];
  }
  if (write) cue.take_gain_db = newGains;
  if (write) console.log("Measured " + name);
}

const arc = comparison["deathless.doom"].lance_dark;
const lance = comparison["voidsworn.lance"].lance;
const flak = comparison["voidsworn.flak"].gun_flak;
const scatter = comparison["corsair.scatter"].gun_tracer;
const separation = Math.min(...arc.after) - Math.max(...lance.after);
function above(label, upper, lower, margin = 0) {
  const gap = Math.min(...upper) - Math.max(...lower);
  if (!upper.length || !lower.length || gap <= margin) {
    failures++;
    console.error(`FAIL ${label}: ${fmt(gap)} dB of separation, needs more than ${margin} dB`);
  }
}
above("Corona arc over Lance array", arc.after, lance.after, 3);
for (let band = 1; band < fireBands.length; band++) {
  above(`fire band ${band} over ${band - 1}`, fireBands[band], fireBands[band - 1]);
}
above("weakest shield break over loudest capital shot", shieldBreaks, fireBands.at(-1));
above("weakest shield break over loudest shield hit", shieldBreaks, shieldHits);
const summary = "Weapon loudness " + (failures ? "FAIL" : "PASS") + ". " + authoredTakes + " takes across " + routes +
  " cue routes, " + total + " take/profile pairs across " + profiles + " profiles. " + failures +
  " failures, worst error " + fmt(worst) + " dB, highest peak " + fmt(topPeak) + " dBTP.";
const range = xs => xs.length ? fmt(Math.min(...xs)) + " to " + fmt(Math.max(...xs)) : "empty";
const lines = [
  "# Weapon and shield loudness",
  "",
  "Corona arc reads as the heavier shot on the meter. Every nominal arc take is at least **" + fmt(separation) +
    " dB** above every nominal Lance array take. The arc adds a stronger and longer low body from a recorded keeper.",
  "",
  "| Shot | Target dBFS | Measured 250 ms RMS (dBFS) | Low layer relative to strongest source layer | Low layer window |",
  "| --- | ---: | --- | ---: | ---: |",
  ...[["Corona arc", arc], ["Lance array", lance], ["Flak battery", flak], ["Scatter gun (per shot)", scatter]].map(([name, r]) =>
    "| " + [name, fmt(r.shape.target), range(r.after), Math.round(r.shape.body * 100) + "%", (r.shape.body ? r.shape.duration : 0) + " s"].join(" | ") + " |"),
  "",
  summary,
  "",
  ...fireBands.map((levels, band) => "Fire band " + band + ": " + range(levels) + " dBFS."),
  "Shield hits: " + range(shieldHits) + " dBFS. Shield breaks: " + range(shieldBreaks) + " dBFS.",
  "",
  "Per-shot weight reads kind, damage and role from Godot's weapon data. Contact weight also uses graze, solid, heavy or kill. " +
    "Rated shot count only adds weight to the shared salvo tail. The heaviest rated salvo among the first four shots that actually start sets the tail weight and gain. " +
    "Ties keep the higher tail gain. Different weapons still share the overlap count and thinning when they are in the same cue group. " +
    "The check requires non-overlapping nominal fire bands and shield breaks above both capital fire and normal shield hits. " +
    "Named fire routes use the actual weapon band. Shared fire and contact routes are checked at each supported band.",
  "",
  "Dry mono renders use the runtime cue profiles, per-take trims, layer delays, pitch rates and low body, at Volume 0.8 and Effects 1.0. " +
    "The rolling meter pads clips shorter than 250 ms with zeros. It checks nominal pitch and both jitter extremes against " +
    "3 dB and FFmpeg's -1 dBTP limit (dry, before bus effects). Reverb, the bus chain, camera distance, twin-barrel gains, grazes, salvo thinning and deliberately quiet companion hits still apply in battle. " +
    "Charges, interceptions, death, UI and ambience are outside the fire and contact pass. Four choices stay, with pitch reprises for short sets and no immediate repeat.",
  "",
  "## Reproduce",
  "",
  "`node godot/audio/test/weapon_loudness.js --report contrib/codex/issue-2465/loudness.md`. FFmpeg must be on PATH or in `FFMPEG_EXE`. " +
    "Set `GODOT_EXE` if the console executable is not in the PC bundle or on PATH. `--write-mix` rebuilds trims after cue or rules changes.",
  "",
  "| Cue | Weight band | Target dBFS | Nominal 250 ms RMS per take | Worst error dB | Highest dBTP |",
  "| --- | ---: | ---: | --- | ---: | ---: |",
  ...rows,
];
console.log(summary);
for (const row of rows) console.log(row);
if (write && !failures) writeMix();
if (reportAt >= 0) {
  const report = process.argv[reportAt + 1];
  fs.mkdirSync(path.dirname(report), { recursive: true });
  fs.writeFileSync(report, lines.join("\n") + "\n");
}
process.exitCode = Number(failures > 0);
