"""Wire Ryan's Sound J1 picks (issue 3147 run 3) into godot/audio.

Use master_keepers.py with keepers_j1.json first, then run once on a checkout where J1 is not wired yet:
  python3 contrib/opus/tools/sound/wire_j1.py --mastered <folder>
Each keeper's "set" names its clip set in clips/index.json; the file keeps its take name (<set source>_<take>.ogg).
Levels: a new set plays as loud (loudest 50 ms, each layer at its own rate) as the layers it replaces did.
Rows (contrib/opus/sound/wiring_wavei.json):
  variant   the faction branch's layers become the new set; the branch keeps its other keys (duration, lead).
  overlay   board_grapple.chorus: only the additive overlay swaps (replace stays false) and its synth array clears.
  layer     hit_heavy base: only the delayed "debris" layer swaps; delay and jitter stay. Rebuild take_gain_db after
            (node godot/audio/test/weapon_loudness.js --write-mix).
  new       a new replace branch matched to the level that faction hears today (the base fallback).
Needs numpy and ffmpeg. Prints WIRE J1 PASS and every level.
"""
import argparse, json, os, shutil
import numpy as np
from wire_gate2 import G, ROOT, SR, load, loud

SOUND = os.path.join(ROOT, "contrib", "opus", "sound")

# (set, cue, variant, mode)
ROWS = [
    ("boom_s_chorus_j1", "boom_s", "chorus", "variant"),
    ("death_tail_chorus_j1", "death_tail", "chorus", "variant"),
    ("death_vent_chorus_j1", "death_vent", "chorus", "variant"),
    ("death_run_chorus_j1", "death_run", "chorus", "variant"),
    ("chunk_cool_chorus_j1", "chunk_cool", "chorus", "variant"),
    ("hulk_vent_chorus_j1", "hulk_vent", "chorus", "variant"),
    ("death_crack_chorus_j1", "death_crack", "chorus", "variant"),
    ("death_powerdown_chorus_j1", "death_powerdown", "chorus", "variant"),
    ("boom_s_ithar_j1", "boom_s", "ithar", "variant"),
    ("boom_l_ithar_j1", "boom_l", "ithar", "variant"),
    ("death_tail_ithar_j1", "death_tail", "ithar", "variant"),
    ("death_vent_ithar_j1", "death_vent", "ithar", "variant"),
    ("death_run_ithar_j1", "death_run", "ithar", "variant"),
    ("chunk_cool_ithar_j1", "chunk_cool", "ithar", "variant"),
    ("death_powerdown_ithar_j1", "death_powerdown", "ithar", "variant"),
    ("board_grapple_chorus_j1", "board_grapple", "chorus", "overlay"),
    # HELD: ("hit_heavy_debris_j1", "hit_heavy", None, "layer"). The picked takes are 0.8 s, so the heavy hit would end
    # at 1.13 s and fail the capital-hit tail rule (sound_weight_check: 2.4 s, issue 771, R187). The old debris (1.4 s
    # at rate 0.6) stays live until the Board settles a longer take or the rule.
    ("lance_charge_deathless_nlance_j1", "lance_charge", "deathless.nlance", "new"),
    ("wreck_deathless_j1", "wreck", "deathless", "new"),
    ("hit_heavy_deathless_j1", "hit_heavy", "deathless", "new"),
]


def at_rate(x, r):
    if not r or float(r) == 1.0:
        return x
    t = np.arange(0, len(x), float(r))
    return np.interp(t, np.arange(len(x)), x)


def level(layers, idx, g=1.0):
    """Loudest 50 ms of these layers mixed (first take of each set, each at its rate and delay), in dB."""
    parts = []
    for L in layers:
        if L.get("s") in idx:
            a = at_rate(load(os.path.join(G, "clips", idx[L["s"]][0])), L.get("r", 1))
            parts.append((a, float(L["g"]), int(float(L.get("d", 0)) * SR)))
    if not parts:
        raise ValueError("no sampled layer to match")
    x = np.zeros(max(d + len(a) for a, _, d in parts))
    for a, lg, d in parts:
        x[d:d + len(a)] += lg * a
    return loud(x) + 20 * np.log10(g)


def dump_cues(cues):
    """cues.json text as the repo keeps it: indent 1, each take_gain_db band on one line (weapon_loudness.js style)."""
    fmt = lambda g: "[" + ", ".join(json.dumps(v) for v in g) + "]"
    blocks = []
    for name, cue in cues.items():
        body = {k: v for k, v in cue.items() if k != "take_gain_db"}
        text = "\n".join(" " + line for line in json.dumps(body, indent=1).split("\n"))
        if "take_gain_db" in cue:
            rows = []
            for rid, bands in cue["take_gain_db"].items():
                band_rows = [f'    {json.dumps(b)}: ' + (fmt(t) if isinstance(t, list) else
                             "{ " + ", ".join(json.dumps(k) + ": " + fmt(v) for k, v in t.items()) + " }")
                             for b, t in bands.items()]
                rows.append(f"   {json.dumps(rid)}: {{\n" + ",\n".join(band_rows) + "\n   }")
            text = text[:-3] + ',\n  "take_gain_db": {\n' + ",\n".join(rows) + "\n  }\n }"
        blocks.append(f" {json.dumps(name)}: " + text[1:])
    return "{\n" + ",\n".join(blocks) + "\n}\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mastered", required=True)
    a = ap.parse_args()
    cue_file, idx_file = os.path.join(G, "cues.json"), os.path.join(G, "clips", "index.json")
    cues, idx = json.load(open(cue_file)), json.load(open(idx_file))
    keepers = json.load(open(os.path.join(SOUND, "keepers_j1.json")))["keepers"]
    files = {}
    wired = {r[0] for r in ROWS}
    for k in keepers:
        if k["set"] in wired:
            files.setdefault(k["set"], []).append(k["out"] + ".ogg")
    for sid in files:
        if sid in idx:
            raise SystemExit(sid + " is already indexed: run on a checkout without J1")
    for sid, cue, var, mode in ROWS:
        c = cues[cue]
        vs = c.setdefault("variants", {})
        names = files[sid]
        for n in names:
            shutil.copyfile(os.path.join(a.mastered, n), os.path.join(G, "clips", n))
        new_db = loud(load(os.path.join(G, "clips", names[0])))
        if mode == "variant":
            old = vs[var]
            target = level(old["layers"], idx)
            pj = old["layers"][0].get("pj") if old["layers"] else None
            old["layers"] = [{"s": sid, "g": round(10 ** ((target - new_db) / 20), 3), "r": 1, "d": 0, "pj": pj}]
            old["synth"] = []
            old["replace"] = True
            for L in [x for x in old["layers"]]:
                L.pop("end_rate", None)
        elif mode == "overlay":
            old = vs[var]
            target = level(old["layers"], idx)
            old["layers"] = [{"s": sid, "g": round(10 ** ((target - new_db) / 20), 3), "r": 1, "d": 0, "pj": None}]
            old["synth"] = []
        elif mode == "layer":
            i = next(i for i, L in enumerate(c["layers"]) if L.get("s") == "debris")
            L = c["layers"][i]
            target = level([dict(L, d=0)], idx)
            c["layers"][i] = {"s": sid, "g": round(10 ** ((target - new_db) / 20), 3), "r": 1, "d": L["d"], "pj": L.get("pj")}
        else:
            if var in vs:
                raise SystemExit(f"{cue}.{var} already exists")
            target = level(c["layers"], idx)
            row = {"replace": True, "layers": [{"s": sid, "g": round(10 ** ((target - new_db) / 20), 3), "r": 1, "d": 0, "pj": None}],
                   "synth": []}
            if "duration" in c:
                row["duration"] = c["duration"]
            vs[var] = row
        idx[sid] = names
        print(f"{sid}: {cue}{'.' + var if var else ''} {mode}, {len(names)} take(s), target {target:.1f} dB, "
              f"layer g {10 ** ((target - new_db) / 20):.3f}")
    with open(cue_file, "w", encoding="utf-8", newline="\n") as f:
        f.write(dump_cues(cues))
    with open(idx_file, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(idx, indent=0) + "\n")
    print(f"WIRE J1 PASS: {len(ROWS)} routes, {sum(len(v) for v in files.values())} clips")


if __name__ == "__main__":
    main()
