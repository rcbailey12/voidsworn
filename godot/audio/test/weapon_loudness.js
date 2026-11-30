// Headless dry cue audit for issue 2465. Set FFMPEG_EXE if ffmpeg is not on PATH.
// node godot/audio/test/weapon_loudness.js [--write-mix] [--report board/issue-2465-loudness.md]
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
const minFrames = sr * 0.4; // one full BS.1770 integration window
const peakCeiling = -1;
const ffmpeg = process.env.FFMPEG_EXE || "ffmpeg";
const write = process.argv.includes("--write-mix");
const reportAt = process.argv.indexOf("--report");
const decodeCache = new Map();
const meterCache = new Map();
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "weapon-loudness-"));
const [rawIn, rawOut, meterLog] = ["input.f32", "output.f32", "meter.txt"].map(f => path.join(scratch, f));
process.on("exit", () => {
  for (const file of [rawIn, rawOut, meterLog]) if (fs.existsSync(file)) fs.unlinkSync(file);
  fs.rmdirSync(scratch);
});

// Keep anti-craft fire, secondary hit debris and shield blocks below the core cues.
// The heavier fire and hit groups sit one step above their ordinary counterparts.
function group(name) {
  if (/^gun_(flak|sq)$/.test(name)) return ["Light fire", -29];
  if (/^gun_(shell|rail)$/.test(name)) return ["Heavy gun fire", -27];
  if (/^gun_/.test(name)) return ["Gun fire", -28];
  if (/^lance/.test(name) && name !== "lance_charge") return ["Lance fire", -26.5];
  if (/^torp/.test(name) && name !== "torp_charge") return ["Torpedo fire", -26];
  if (name === "hit_heavy" || name === "shield_break") return ["Heavy hits and breaks", -25];
  if (name === "shield") return ["Shield blocks", -31];
  if (name === "salvo_tail" || /^patter_/.test(name) || name === "hit_thorn_crumble") return ["Follow-through", -34];
  if (/^hit($|_)/.test(name)) return ["Hull hits", -28];
  return null;
}

function ff(args, input) {
  // The Windows PC runner lets child processes inherit file handles, not anonymous pipes.
  fs.writeFileSync(rawIn, input ?? "");
  const stdio = [fs.openSync(rawIn, "r"), fs.openSync(rawOut, "w"), fs.openSync(meterLog, "w")];
  let p;
  try {
    p = spawnSync(ffmpeg, ["-hide_banner", "-nostats", ...args], { stdio, windowsHide: true });
  } finally {
    stdio.forEach(fd => fs.closeSync(fd));
  }
  const stderr = fs.readFileSync(meterLog, "utf8");
  if (p.error || p.status !== 0) throw new Error(p.error || stderr);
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
    if (!group(name)) return block;
    const clean = block.replace(/,\n  "take_gain_db": \{[\s\S]*?\n  \}(?=\n \}$)/, "");
    const rows = Object.entries(cues[name].take_gain_db).map(([id, gains]) =>
      `   ${JSON.stringify(id)}: [${gains.join(", ")}]`);
    return clean.replace(/\n \}$/, `,\n  "take_gain_db": {\n${rows.join(",\n")}\n  }\n }`);
  });
  if (JSON.stringify(JSON.parse(text)) !== JSON.stringify(cues)) throw new Error("Cue trim write did not round trip");
  fs.writeFileSync(cuePath, text);
}

function render(layers, gain, duration, take, reprises, pitch, trim = 0) {
  const plan = layers.map(l => {
    const file = l.files[take % l.files.length];
    const rate = Math.max(0.25, l.r * (reprises ? reprise[Math.floor(take / l.files.length) % reprise.length] : 1) * (1 + pitch * l.pj));
    return { file, rate, at: Math.round(l.d * sr), g: l.g * gain * 10 ** (trim / 20) };
  });
  const key = JSON.stringify([duration, plan]);
  if (meterCache.has(key)) return meterCache.get(key);
  for (const l of plan) l.pcm = decode(l.file);
  const frames = Math.max(minFrames, duration ? Math.ceil(sr * duration) :
    Math.max(...plan.map(l => l.at + Math.ceil(l.pcm.length / l.rate))));
  const mix = new Float32Array(frames);
  const end = duration ? Math.round(duration * sr) : frames;
  const fade = 0.06 * sr; // sfx.gd interpolates the ending envelope in dB
  for (const l of plan) {
    for (let i = l.at, x = 0; i < end && x < l.pcm.length; i++, x += l.rate) {
      const k = Math.floor(x);
      const a = l.pcm[k], b = l.pcm[k + 1] ?? 0;
      const envelope = duration && i > end - fade ? 10 ** (-4 * (1 - (end - i) / fade)) : 1;
      mix[i] += (a + (b - a) * (x - k)) * l.g * envelope;
    }
  }
  const result = ff(["-f", "f32le", "-ar", String(sr), "-ac", "1", "-i", "pipe:0",
    "-af", "ebur128=peak=true:framelog=verbose", "-f", "null", "-"], Buffer.from(mix.buffer)).stderr;
  const loudness = Number(result.match(/Integrated loudness:\s+I:\s+(-?[\d.]+) LUFS/)?.[1]);
  const peak = Number(result.match(/True peak:\s+Peak:\s+(-?[\d.]+) dBFS/)?.[1]);
  if (!Number.isFinite(loudness) || loudness <= -70 || !Number.isFinite(peak)) throw new Error(result);
  const levels = { loudness, peak };
  meterCache.set(key, levels);
  return levels;
}

const lines = [
  "# Issue 2465 weapon loudness",
  "",
  "Dry mono cue renders at Volume 0.8 and Effects 1.0, before spatial falloff, reverb, master dynamics and other sources. " +
    "The renderer uses each cue's layer delays, relative gains and playback rates, with silence padding to 400 ms only when needed. " +
    "FFmpeg EBU R128 reports integrated loudness in LUFS and oversampled true peak in dBTP. Positional gain, salvo thinning " +
    "and deliberately soft follow-up hits still apply in battle.",
  "",
  "Before and after are paired by take number at nominal pitch. Each after take and both ends of its existing pitch jitter " +
    "must land within 3 LU of target and at or below -1 dBTP. All numbered source takes referenced by a route are retained. " +
    "If that route had fewer than four choices, the short sets repeat with small fixed pitch offsets so there are four distinct mixes. " +
    "Charges, miss pass-bys, craft deployment, death and ambience are outside the fire/contact pass.",
  "",
  "| Cue | Group | Target LUFS | Before per take | After per take | Worst error LU | Highest dBTP |",
  "| --- | --- | ---: | --- | --- | ---: | ---: |",
];
let failures = 0, total = 0, routes = 0, worst = 0, topPeak = -Infinity, beforeMisses = 0;
const fmt = x => x.toFixed(1);

for (const [name, cue] of Object.entries(cues)) {
  const targetGroup = group(name);
  if (!targetGroup) continue;
  const [label, target] = targetGroup;
  const newGains = {};
  for (const [id, variant] of [["", null], ...Object.entries(cue.variants ?? {})]) {
    const layers = route(cue, variant);
    const count = Math.max(4, ...layers.map(l => l.files.length));
    const gain = cue.g * busGain[cue.bus] * sfxGain;
    const duration = variant?.duration ?? cue.duration ?? 0;
    const gains = [], before = [], after = [];
    let routeError = 0, routePeak = -Infinity;
    const current = cue.take_gain_db?.[id];
    if (!write && current?.length !== count) throw new Error(`${name}:${id} needs ${count} take trims`);
    for (let take = 0; take < count; take++) {
      const baseline = render(layers, gain, duration, take, false, 0).loudness;
      const nominal = render(layers, gain, duration, take, true, 0);
      const edge = [-1, 1].map(p => render(layers, gain, duration, take, true, p));
      const maxPeak = Math.max(nominal.peak, ...edge.map(x => x.peak));
      const rounded = db => Math.round(db * 100) / 100;
      let trim = write ? rounded(Math.min(target - nominal.loudness, peakCeiling - 0.1 - maxPeak)) : current[take];
      const measureTake = () => [-1, 0, 1].map(p => render(layers, gain, duration, take, true, p, trim));
      let measured = measureTake();
      // The absolute EBU gate can let in new blocks after a big boost. Use the measured
      // result to center an outlying take, as long as its peaks still have headroom.
      if (write && measured.some(x => Math.abs(x.loudness - target) > 3)) {
        const lv = measured.map(x => x.loudness);
        const shift = Math.min(target - (Math.min(...lv) + Math.max(...lv)) / 2,
          peakCeiling - 0.1 - Math.max(...measured.map(x => x.peak)));
        trim = rounded(trim + shift);
        measured = measureTake();
      }
      const error = Math.max(...measured.map(x => Math.abs(x.loudness - target)));
      const peak = Math.max(...measured.map(x => x.peak));
      if (error > 3.00001 || peak > peakCeiling) failures++;
      routeError = Math.max(error, routeError);
      routePeak = Math.max(peak, routePeak);
      beforeMisses += Number(Math.abs(baseline - target) > 3);
      total++;
      gains.push(trim);
      before.push(fmt(baseline));
      after.push(fmt(measured[1].loudness));
    }
    newGains[id] = gains;
    routes++;
    worst = Math.max(worst, routeError);
    topPeak = Math.max(topPeak, routePeak);
    lines.push(`| ${name}${id ? ` / ${id}` : ""} | ${label} | ${fmt(target)} | ${before.join(", ")} | ${after.join(", ")} | ${fmt(routeError)} | ${fmt(routePeak)} |`);
  }
  if (write) cue.take_gain_db = newGains;
}

const summary = `Weapon loudness ${failures ? "FAIL" : "PASS"}. ${total} takes across ${routes} cue routes. ` +
  `${beforeMisses} takes outside 3 LU before, ${failures} failed after. Worst after ${fmt(worst)} LU, highest peak ${fmt(topPeak)} dBTP.`;
lines.splice(2, 0, summary, "");
lines.push("", "## Movement audio", "",
  "The old move hook skipped very small hulls and used only a quiet puff on slides and turns. " +
  "A full drive voice was around -46 LUFS before position loss at the reported volume. " +
  "The new loop uses the same checked-in low hum with steady faction pitch, lower thrust for jets-only moves, " +
  "and a short jet puff on those moves. It follows the ship and fades out when movement ends. " +
  "Godot's audio check exercises starts, tracking and stops through the battle move hook for 36 faction/class pairs.",
  "", "## Reproduce", "",
  "`node godot/audio/test/weapon_loudness.js --report board/issue-2465-loudness.md` " +
    "with FFmpeg on PATH or set in FFMPEG_EXE. Omit `--report` to print the table without writing any files.");
console.log(summary);
for (const line of lines.slice(8)) console.log(line);
if (write && !failures) writeMix();
if (reportAt >= 0) {
  const report = process.argv[reportAt + 1];
  fs.mkdirSync(path.dirname(report), { recursive: true });
  fs.writeFileSync(report, lines.join("\n") + "\n");
}
process.exitCode = Number(failures > 0);
