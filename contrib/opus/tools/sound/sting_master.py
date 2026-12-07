#!/usr/bin/env python3
"""Issue 3115: trim and level ElevenLabs sting takes (victory, boss victory, defeat).

Usage: python3 sting_master.py <folder with the take mp3s> <out folder> [--require-all] [--end <take>=<seconds> ...]

For every <id>_tN.mp3 under the input folder (searched recursively):
- cuts the leading silence (ElevenLabs takes open with up to 1.9 s of it; 2485 lesson), keeping 10 ms before the first note;
- finds the final chord (the last moment within 20 dB of the take's loudest 50 ms) and keeps its natural ring until it has
  decayed 45 dB below that peak, so the sting ends on the chord itself and never on a fade cut; a 40 ms release starts only
  once the level is already 45 dB down, where it cannot be heard;
- cuts rumble under 32 Hz (2-pole high-pass, every take: a sub-bass drum hit must not set the level), then levels to
  -16 LUFS integrated (the README's sting level), true peak under -1 dBFS. When a short transient peak would hold the
  level down, a gentle look-ahead limiter (ceiling -1.2 dBFS, 5 ms attack, 60 ms release) takes up to 6 dB off that peak
  instead; takes with headroom never touch it (Neon ear review of PR 3117, defeat t2);
- writes <out>/game/<id>_tN.ogg (stereo Vorbis q4, the game's music format) and <out>/page/<id>_tN.mp3 (page preview),
  plus <out>/report.json with each take's length, lead trimmed, tail length and flags against the issue's target lengths.
--require-all fails (exit 1) unless exactly the 12 run 1 takes (TAKES below) were found and mastered; the full-run
remaster bat uses it. Two files with the same take name anywhere under the input folder always fail.
--end <id>_tN=<s> cuts a take at a chosen second (after the lead trim) when it runs on past its final chord; it is reported.
"""
import json, os, re, subprocess, sys
import numpy as np

SR = 48000
FFMPEG = os.environ.get("FFMPEG") or "ffmpeg"  # the PC bat points this at its ffmpeg.exe
HIGHPASS = "highpass=f=32:poles=2"
CEILING_DB = -1.2  # limiter ceiling; the encode check below keeps the Ogg under -1 dBFS true peak
MAX_LIMIT_DB = 6.0  # most the limiter may take off a peak; past that the take stays quieter and is flagged
TARGET = {"sting_victory_3115": (4.0, 8.0), "sting_champion_3115": (6.0, 10.0), "sting_lose_3115": (4.0, 6.0)}
LUFS = -16.0
TAKES = sorted("%s_t%d" % (sid, n) for sid in TARGET for n in range(1, 5))


def load(p):
    r = subprocess.run([FFMPEG, "-v", "error", "-i", p, "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"],
                       capture_output=True, check=True)
    return np.frombuffer(r.stdout, dtype=np.float32).reshape(-1, 2).astype(np.float64)


def loudness(x):
    r = subprocess.run([FFMPEG, "-hide_banner", "-nostats", "-f", "f64le", "-ac", "2", "-ar", str(SR), "-i", "-",
                        "-af", "ebur128=peak=true", "-f", "null", "-"], input=x.tobytes(), capture_output=True)
    t = r.stderr.decode()
    i = float(re.findall(r"I:\s+(-?[\d.]+) LUFS", t)[-1])
    pk = float(re.findall(r"Peak:\s+(-?[\d.inf]+) dBFS", t)[-1])
    return i, pk


def filt(x, af):
    r = subprocess.run([FFMPEG, "-v", "error", "-f", "f64le", "-ac", "2", "-ar", str(SR), "-i", "-", "-af", af,
                        "-f", "f64le", "-ac", "2", "-ar", str(SR), "-"], input=x.tobytes(), capture_output=True, check=True)
    y = np.frombuffer(r.stdout, dtype=np.float64).reshape(-1, 2).copy()
    if len(y) < len(x):
        y = np.vstack([y, np.zeros((len(x) - len(y), 2))])
    return y[: len(x)]


def env_db(x, win=0.05):
    k = int(win * SR)
    m = (x ** 2).mean(1)
    n = len(m) // k
    e = m[: n * k].reshape(n, k).mean(1)
    return 10 * np.log10(e + 1e-12), k


def master(x, end_override=None):
    lead = max(0, int(np.argmax(np.abs(x).max(1) > 0.01)) - int(0.010 * SR))
    y = filt(x[lead:], HIGHPASS)
    e, k = env_db(y)
    peak = e.max()
    last_loud = int(np.nonzero(e > peak - 20)[0][-1])
    if end_override is not None:
        end = min(len(y), int(end_override * SR))
        how = "cut by hand at %.2f s" % end_override
    else:
        quiet = np.nonzero(e[last_loud:] < peak - 45)[0]
        # keep the whole first quiet block, so the 40 ms release below sits inside audio already 45 dB down
        end = min(len(y), (last_loud + int(quiet[0]) + 1) * k) if len(quiet) else len(y)
        how = "natural decay to -45 dB" if len(quiet) else "file ended before -45 dB"
    y = y[:end].copy()
    r = int(0.040 * SR)
    if len(y) > r:
        y[-r:] *= (0.5 + 0.5 * np.cos(np.linspace(0, np.pi, r)))[:, None]
    g3 = int(0.003 * SR)
    y[:g3] *= np.linspace(0, 1, g3)[:, None]
    i, pk = loudness(y)
    g = LUFS - i
    limited = 0.0
    if pk + g > CEILING_DB:
        limited = min(pk + g - CEILING_DB, MAX_LIMIT_DB)
        g = CEILING_DB - pk + limited
    y0 = y
    y = y0 * 10 ** (g / 20)
    for _ in range(3):
        if limited <= 0:
            break
        # the limiter shaves a little loudness off with the peak: measure, add back the shortfall, limit again
        y = filt(y0 * 10 ** (g / 20), "alimiter=limit=%sdB:attack=5:release=60:level=false:latency=1" % CEILING_DB)
        short = LUFS - loudness(y)[0]
        if short < 0.15 or limited >= MAX_LIMIT_DB:
            break
        step = min(short, MAX_LIMIT_DB - limited)
        g += step
        limited += step
    # how the file itself ended: the last 0.5 s level relative to the peak shows a vendor fade or a hard stop
    end_db = float(env_db(x[-int(0.5 * SR):])[0].mean() - peak)
    return y, dict(lead_trimmed_s=round(lead / SR, 3), final_chord_s=round(last_loud * k / SR, 2),
                   tail_s=round((end - last_loud * k) / SR, 2), sec=round(len(y) / SR, 2), ending=how,
                   gain_db=round(g, 2), limiter_db=round(limited, 2), raw_sec=round(len(x) / SR, 2), raw_last_half_s_db=round(end_db, 1))


def enc(y, path, codec):
    args = ["-c:a", "libvorbis", "-q:a", "4"] if codec == "ogg" else ["-c:a", "libmp3lame", "-b:a", "192k"]
    subprocess.run([FFMPEG, "-v", "error", "-y", "-f", "f64le", "-ac", "2", "-ar", str(SR), "-i", "-", *args, path],
                   input=y.tobytes(), check=True)


def main(a):
    if len(a) < 2:
        print(__doc__)
        return 2
    src, out = a[0], a[1]
    ends = {}
    require_all = False
    rest = a[2:]
    while rest:
        if rest[0] == "--require-all":
            require_all = True
            rest = rest[1:]
            continue
        if rest[0] != "--end" or len(rest) < 2:
            print(__doc__)
            return 2
        k, v = rest[1].split("=")
        ends[k] = float(v)
        rest = rest[2:]
    os.makedirs(out + "/game", exist_ok=True)
    os.makedirs(out + "/page", exist_ok=True)
    takes = []
    for d, _, fs in os.walk(src):
        takes += [os.path.join(d, f) for f in fs if re.match(r"sting_\w+_3115_t\d+\.mp3$", f)]
    names = [os.path.basename(p)[:-4] for p in takes]
    dup = sorted({n for n in names if names.count(n) > 1})
    if dup:
        print("FAILED: the same take found twice under", src, ":", ", ".join(dup))
        return 1
    if require_all and sorted(names) != TAKES:
        print("FAILED: --require-all needs exactly the 12 takes; missing:",
              ", ".join(sorted(set(TAKES) - set(names))) or "none", "; extra:", ", ".join(sorted(set(names) - set(TAKES))) or "none")
        return 1
    rep = {}
    for p in sorted(takes):
        name = os.path.basename(p)[:-4]
        sid = name.rsplit("_t", 1)[0]
        y, info = master(load(p), ends.get(name))
        enc(y, f"{out}/game/{name}.ogg", "ogg")
        enc(y, f"{out}/page/{name}.mp3", "mp3")
        li, lp = loudness(load(f"{out}/game/{name}.ogg"))
        if lp > -1.0:
            # the lossy encode can overshoot the pre-encode ceiling a few tenths: drop the gain by the overshoot, once
            g = -1.1 - lp
            y *= 10 ** (g / 20)
            info["gain_db"] = round(info["gain_db"] + g, 2)
            enc(y, f"{out}/game/{name}.ogg", "ogg")
            enc(y, f"{out}/page/{name}.mp3", "mp3")
            li, lp = loudness(load(f"{out}/game/{name}.ogg"))
        info.update(lufs=round(li, 1), peak_dbfs=round(lp, 1))
        lo, hi = TARGET.get(sid, (0, 99))
        flags = []
        if info["sec"] < lo:
            flags.append("shorter than %.0f s" % lo)
        if info["sec"] > hi:
            flags.append("longer than %.0f s: check for bars after the final chord, cut with --end" % hi)
        if info["limiter_db"] >= MAX_LIMIT_DB:
            flags.append("limiter at its %.0f dB cap: still under -16 LUFS" % MAX_LIMIT_DB)
        if lp > -1.0:
            flags.append("encoded peak %.1f dBFS over the -1 dBFS ceiling" % lp)
        if info["ending"] != "natural decay to -45 dB":
            flags.append(info["ending"])
        info["flags"] = flags
        rep[name] = info
        print(f"{name}: {info['sec']} s, lead {info['lead_trimmed_s']} s, tail {info['tail_s']} s, "
              f"{info['lufs']} LUFS, peak {info['peak_dbfs']}" + ("  FLAG " + "; ".join(flags) if flags else ""))
    with open(out + "/report.json", "w") as f:
        json.dump(rep, f, indent=1)
    if not rep:
        print("no sting takes found under", src)
        return 1
    if require_all and sorted(rep) != TAKES:
        print("FAILED: mastered", len(rep), "of the 12 takes")
        return 1
    if require_all:
        print("all 12 takes mastered:", ", ".join(TAKES))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
