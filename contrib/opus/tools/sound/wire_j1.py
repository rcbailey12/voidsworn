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
  const     shield_sputter lives in godot/audio/sfx.gd (SHIELD_SPUTTER), not cues.json: its layers line swaps there.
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
    # Run 4 (Ryan Dec 7 17:43): the 2 s debris take. The r3 picks (0.8 s) stay mastered as a fallback set, not wired.
    ("hit_heavy_debris_j1", "hit_heavy", None, "layer"),
    ("shield_sputter_j1", "shield_sputter", None, "const"),
    ("lance_charge_deathless_nlance_j1", "lance_charge", "deathless.nlance", "new"),
    ("wreck_deathless_j1", "wreck", "deathless", "new"),
    ("hit_heavy_deathless_j1", "hit_heavy", "deathless", "new"),
    # Run 6 (Ryan Dec 8 02:13-02:16 UTC): acid blend C and the hulk_vent_ithar r5 t1 redo. Wire with --only.
    ("hulk_vent_ithar_j1", "hulk_vent", "ithar", "variant"),
    ("acid_sizzle_j1", "acid_sizzle", None, "const"),
]

# const rows: the sfx.gd constant, the layers it played before (for the level match) and the comment line.
CONSTS = {
    "shield_sputter": ("SHIELD_SPUTTER", [{"s": "arc", "d": 0.0, "g": 0.35, "r": 1.2},
                                          {"s": "patterShield", "d": 0.085, "g": 0.5, "r": 0.78}],
                       "Issue 3147 run 4: Ryan's pick (shield_sputter r4 t2), level-matched to the old arc and patterShield pair.",
                       0.05),
    "acid_sizzle": ("ACID_SIZZLE", [{"s": "lasSear", "d": 0.0, "g": 0.55, "r": 0.84}],
                    "Issue 3147 run 6: Ryan's pick (acid blend C, Dec 8 2026), level-matched to the old lasSear layer.",
                    0.08),
}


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
    ap.add_argument("--only", default="", help="comma list of sets to wire (others already wired)")
    a = ap.parse_args()
    only = {x for x in a.only.split(",") if x}
    rows = [r for r in ROWS if not only or r[0] in only]
    cue_file, idx_file = os.path.join(G, "cues.json"), os.path.join(G, "clips", "index.json")
    cues, idx = json.load(open(cue_file)), json.load(open(idx_file))
    sfx_file = os.path.join(G, "sfx.gd")
    sfx = open(sfx_file, encoding="utf-8").read()
    keepers = json.load(open(os.path.join(SOUND, "keepers_j1.json")))["keepers"]
    files = {}
    wired = {r[0] for r in rows}
    for k in keepers:
        if k["set"] in wired:
            files.setdefault(k["set"], []).append(k["out"] + ".ogg")
    for sid in files:
        if sid in idx:
            raise SystemExit(sid + " is already indexed: run on a checkout without J1")
    for sid, cue, var, mode in rows:
        c = cues.get(cue, {})
        vs = c.setdefault("variants", {}) if mode != "const" else {}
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
            # Rate 0.92 (about 1.4 semitones down): the 2 s take then still ends the heavy hit past its 2.4 s
            # capital-hit tail under the layer's own pitch jitter (sound_weight_check, issue 771).
            c["layers"][i] = {"s": sid, "g": round(10 ** ((target - new_db) / 20), 3), "r": 0.92, "d": L["d"], "pj": L.get("pj")}
        elif mode == "const":
            const, old, note, pj = CONSTS[cue]
            target = level(old, idx)
            head = f"const {const} := {{"
            i = sfx.index(head)
            j = sfx.index("\n}\n", i)
            block = sfx[i:j]
            k = block.index('\t"layers": ')
            if "\t# Issue 3147" in block[:k]:  # replace an earlier run's comment, never stack them
                k = block.index("\t# Issue 3147")
            g = round(10 ** ((target - new_db) / 20), 3)
            sfx = sfx[:i] + block[:k] + f'\t# {note}\n' \
                f'\t"layers": [{{"s": "{sid}", "d": 0.0, "g": {g}, "r": 1.0, "pj": {pj}}}],' + sfx[j:]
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
    with open(sfx_file, "w", encoding="utf-8", newline="\n") as f:
        f.write(sfx)
    with open(idx_file, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(idx, indent=0) + "\n")
    print(f"WIRE J1 PASS: {len(rows)} routes, {sum(len(v) for v in files.values())} clips")


if __name__ == "__main__":
    main()
