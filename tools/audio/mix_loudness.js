// Issue 3118: how loud the battle effects sit against the music, measured on a real battle.
// node tools/audio/mix_loudness.js [--out DIR] [--secs 60] [--seed 359] [--measure-only] [--compare BEFORE_DIR]
// Plays the same bot battle three times with godot/bench/mix_capture.gd (full mix, music only, effects only, default
// settings), then measures each WAV with FFmpeg's EBU R128 meter: integrated loudness (LUFS), loudness range, true peak and
// the median and 90th percentile of the 3 s short-term loudness (the 90th is the busy moments). It writes DIR/report.md and
// DIR/<part>.mp3 to listen to. --measure-only re-measures WAVs already in DIR; --compare adds a before column.
// Target (issue 3118): effects-only about 3 to 6 LU over music-only, integrated; the full mix peak stays under the -1 dBFS
// limiter ceiling. Set GODOT_EXE and FFMPEG_EXE if they are not on PATH.
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..", "..");
const arg = (name, def) => { const i = process.argv.indexOf(name); return i >= 0 ? process.argv[i + 1] : def; };
const out = path.resolve(arg("--out", path.join(root, "godot", "audio", "test", "results", "mix_capture")));
const secs = arg("--secs", "60");
const seed = arg("--seed", "359");
const compare = arg("--compare", "");
const godot = process.env.GODOT_EXE || "godot";
const ffmpeg = process.env.FFMPEG_EXE || "ffmpeg";
const PARTS = ["full", "music", "effects"];

function run(cmd, args, log) {
  const p = spawnSync(cmd, args, { encoding: "utf8", windowsHide: true, maxBuffer: 1 << 28, timeout: 600000 });
  if (log) fs.writeFileSync(log, (p.stdout || "") + (p.stderr || ""));
  if (p.error || p.status !== 0) throw new Error(`${cmd} failed (${p.error || "exit " + p.status})` + (log ? `, see ${log}` : ""));
  return (p.stdout || "") + (p.stderr || "");
}

function capture(part) {
  console.log(`capturing ${part} (${secs} s from the first shot)...`);
  const wav = path.join(out, part + ".wav");
  if (fs.existsSync(wav)) fs.unlinkSync(wav);   // an old WAV never passes for this run's (Artoo, PR 3144)
  const text = run(godot, ["--headless", "--path", path.join(root, "godot"), "--script", "res://bench/mix_capture.gd", "--",
    "--out", out, "--part", part, "--secs", secs, "--seed", seed], path.join(out, part + "_log.txt"));
  if (!/mix capture: wrote/.test(text)) throw new Error(`no ${part}.wav; see ${path.join(out, part + "_log.txt")}`);
}

function pct(list, q) {
  const s = [...list].sort((a, b) => a - b);
  return s.length ? s[Math.min(s.length - 1, Math.floor(q * s.length))] : NaN;
}

function measure(dir, part) {
  const wav = path.join(dir, part + ".wav");
  if (!fs.existsSync(wav)) return null;
  const text = run(ffmpeg, ["-hide_banner", "-nostats", "-i", wav, "-af", "ebur128=peak=true", "-f", "null", "-"]);
  const summary = text.slice(text.lastIndexOf("Summary:"));
  const num = re => { const m = summary.match(re); return m ? parseFloat(m[1]) : NaN; };
  const short = [...text.matchAll(/ S:\s*(-?[0-9.]+)/g)].map(m => parseFloat(m[1])).filter(x => x > -70);
  const d = text.match(/Duration: (\d+):(\d+):([0-9.]+)/);
  const length = d ? +d[1] * 3600 + +d[2] * 60 + parseFloat(d[3]) : NaN;
  // Real-time capture loses a little at the start; anything shorter than 95 percent of the request is a broken run.
  if (!(length >= 0.95 * parseFloat(secs))) throw new Error(`${wav} is ${length.toFixed(1)} s, not about ${secs} s: an incomplete capture`);
  return { length, I: num(/I:\s*(-?[0-9.]+) LUFS/), LRA: num(/LRA:\s*(-?[0-9.]+) LU/), peak: num(/Peak:\s*(-?[0-9.]+) dBFS/),
    s50: pct(short, 0.5), s90: pct(short, 0.9) };
}

const f1 = x => Number.isFinite(x) ? x.toFixed(1) : "-";
fs.mkdirSync(out, { recursive: true });
if (!process.argv.includes("--measure-only")) PARTS.forEach(capture);
const now = Object.fromEntries(PARTS.map(p => [p, measure(out, p)]));
const before = compare ? Object.fromEntries(PARTS.map(p => [p, measure(path.resolve(compare), p)])) : null;
for (const p of PARTS) {
  if (fs.existsSync(path.join(out, p + ".wav")))
    run(ffmpeg, ["-hide_banner", "-y", "-v", "error", "-i", path.join(out, p + ".wav"), "-b:a", "192k", path.join(out, p + ".mp3")]);
}
const rows = ["| Part | Integrated (LUFS) | Short-term median | Short-term 90th | Range (LU) | Peak (dBFS) |", "|---|---|---|---|---|---|"];
for (const [label, set] of before ? [["before", before], ["now", now]] : [["now", now]]) {
  for (const p of PARTS) {
    const m = set[p];
    if (m) rows.push(`| ${label} ${p} | ${f1(m.I)} | ${f1(m.s50)} | ${f1(m.s90)} | ${f1(m.LRA)} | ${f1(m.peak)} |`);
  }
}
const gap = set => set.effects && set.music ? set.effects.I - set.music.I : NaN;
const busy = set => set.effects && set.music ? set.effects.s90 - set.music.s90 : NaN;
rows.push("", `Effects over music, integrated: ${before ? f1(gap(before)) + " LU before, " : ""}${f1(gap(now))} LU now (target 3 to 6).`);
rows.push(`Effects over music, busy moments (90th short-term): ${before ? f1(busy(before)) + " LU before, " : ""}${f1(busy(now))} LU now.`);
const ok = gap(now) >= 3 && gap(now) <= 6 && now.full && now.full.peak < -1;
rows.push(`Full mix peak ${f1(now.full?.peak)} dBFS (limiter ceiling -1). ${ok ? "IN TARGET" : "OUT OF TARGET"}`);
fs.writeFileSync(path.join(out, "report.md"), `# Battle mix loudness (seed ${seed}, ${secs} s from the first shot)\n\n` + rows.join("\n") + "\n");
console.log(rows.join("\n"));
console.log(`report and mp3s: ${out}`);
process.exitCode = ok ? 0 : 2;
