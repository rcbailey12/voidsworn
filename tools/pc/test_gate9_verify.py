"""Pure-CPU unit tests for tools/pc/gate9_verify.py (no Godot, Blender, or GPU required)."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

PC_DIR = Path(__file__).resolve().parent
if str(PC_DIR) not in sys.path:
    sys.path.insert(0, str(PC_DIR))
import gate9_verify as g9


def _wjson(path: Path, data: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n")


def _make_ship(
    root: Path, code: str, *, fac: str = "corsair", cls: str = "Cruiser", wing: str = "",
    glb: bytes = b"glTF", tex: bytes = b"png", with_companions: bool = False, leftover: str | None = None,
) -> dict:
    d = root / code
    d.mkdir(parents=True, exist_ok=True)
    (d / f"{code}.glb").write_bytes(glb)
    (d / f"{code}_base.png").write_bytes(tex)
    files = {p.name: {"bytes": p.stat().st_size, "sha256": g9.sha256_file(p)} for p in (d / f"{code}.glb", d / f"{code}_base.png")}
    entry: dict = {"faction": fac, "cls": cls, "files": files}
    if wing:
        entry["wing_role"] = wing
    _wjson(d / "manifest_entry.json", entry)
    _wjson(d / f"{code}_check.json", {"ok": True, "problems": [], "glb_sha256": files[f"{code}.glb"]["sha256"]})
    _wjson(d / f"{code}_export.json", {"code": code, "files": files, "manifest": entry})
    if with_companions:
        (d / f"{code}_damage.glb").write_bytes(b"damage-glb")
        (d / f"{code}_wreck.glb").write_bytes(b"wreck-glb")
    if leftover:
        (d / leftover).write_bytes(b"stale-leftover-map")
    return entry


def _write_gen_outputs(gen_dir: Path, ships: dict[str, dict]) -> Path:
    gen_m = gen_dir / "manifest.json"
    _wjson(gen_m, {"ships": ships})
    for code, row in ships.items():
        for rel, key in ((f"ships/{code}.scn", "res"), (f"shields/{code}.res", "shield"), (f"damage/{code}_damage.scn", "damage"), (f"wreck/{code}_wreck.scn", "wreck")):
            if row.get(key):
                p = gen_dir / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(key, encoding="utf-8")
    return gen_m


def _pack_vdc2(key: str, comp: bytes = g9.ZSTD_FRAME_MAGIC + b"\x01\x02", orig: int = 1024, mode: int = g9.VDC2_COMP_MODE_ZSTD) -> bytes:
    payload = struct.pack("<4sIq", g9.VDC2_MAGIC, mode, orig) + comp
    return hashlib.sha256(key.encode("ascii") + payload).digest() + payload


STUB_SCRIPT = """
import json, pathlib, sys
a = sys.argv[1:]
ships_dir, gen_dir = pathlib.Path(a[a.index('--ships') + 1]), pathlib.Path(a[a.index('--gen') + 1])
sub, out = json.loads((ships_dir / 'manifest.json').read_text('utf-8')), {}
for code, row in sub['ships'].items():
    scn = gen_dir / 'ships' / f'{code}.scn'
    scn.parent.mkdir(parents=True, exist_ok=True); scn.write_text('scn', 'utf-8')
    e = {'v': 3, 'lod_v': 1, 'res': scn.as_posix(), 'look_bake': 'v4|stub|ok'}
    if row['faction'] in ('corsair', 'hullbreakers', 'voidsworn', 'sunward', 'hegemony', 'meridian', 'ithar', 'glasswrights'):
        sh = gen_dir / 'shields' / f'{code}.res'
        sh.parent.mkdir(parents=True, exist_ok=True); sh.write_text('res', 'utf-8')
        e['shield'] = sh.as_posix()
    for kind in ('damage', 'wreck'):
        if (ships_dir / code / f'{code}_{kind}.glb').is_file():
            cp = gen_dir / kind / f'{code}_{kind}.scn'
            cp.parent.mkdir(parents=True, exist_ok=True); cp.write_text(kind, 'utf-8')
            e[kind] = cp.as_posix()
    out[code] = e
(gen_dir / 'manifest.json').write_text(json.dumps({'ships': out}), 'utf-8')
print(f'[assets] ships refreshed: {len(out)} A4 ships in {gen_dir / "manifest.json"}')
if (gen_dir.parent / 'emit_script_error').exists():
    print('SCRIPT ERROR: Parse Error: simulated rc0 error', file=sys.stderr)
if (gen_dir.parent / 'emit_nonzero').exists():
    sys.exit(2)
"""


class Gate9VerifyTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def test_prepare_subset_companions_leftovers_and_live_gen_guard(self) -> None:
        proj, cand = self.root / "godot", self.root / "cand"
        live = proj / "assets" / "ships"
        rows = {
            "C15s_23": _make_ship(live, "C15s_23", fac="corsair", cls="Cruiser", with_companions=True, leftover="C15s_23_old_base.jpg"),
            "V17_37": _make_ship(live, "V17_37", fac="voidsworn", cls="Battleship"),
            "voidsworn_SF3": _make_ship(live, "voidsworn_SF3", fac="voidsworn", cls="Squadron", wing="fighter"),
            "B23_51": _make_ship(live, "B23_51", fac="chorus", cls="Squadron"),
        }
        c14 = _make_ship(cand, "C14s_23", fac="corsair", cls="Destroyer", glb=b"new-c14", with_companions=True)
        rows["C14s_23"] = {"faction": "corsair", "cls": "Destroyer", "files": c14["files"]}
        lm = live / "manifest.json"
        _wjson(lm, {"ships": rows})

        info = g9.prepare_subset_root(["C14s_23", "C15s_23", "voidsworn_SF3", "B23_51"], live, {"C14s_23": cand / "C14s_23"}, lm, self.root / "stage")
        sub_dir = Path(info["subset_ships_dir"])
        self.assertEqual(sorted(p.name for p in sub_dir.iterdir() if p.is_dir()), ["B23_51", "C14s_23", "C15s_23", "voidsworn_SF3"])
        self.assertTrue((sub_dir / "C15s_23" / "C15s_23_damage.glb").is_file() and (sub_dir / "C15s_23" / "C15s_23_wreck.glb").is_file())
        self.assertFalse((sub_dir / "C15s_23" / "C15s_23_old_base.jpg").exists())
        self.assertEqual(info["unlisted_leftovers"], {"C15s_23": ["C15s_23_old_base.jpg"]})

        sub_doc = json.loads(Path(info["subset_manifest_path"]).read_text("utf-8"))
        self.assertNotIn("C15s_23_damage.glb", sub_doc["ships"]["C15s_23"]["files"])
        self.assertIn("C15s_23_damage.glb", sub_doc["ships"]["C15s_23"]["companions"])
        self.assertEqual(sub_doc["ships"]["voidsworn_SF3"]["wing_role"], "fighter")
        self.assertNotIn("wing_role", sub_doc["ships"]["B23_51"])

        cmd = info["command"]
        self.assertTrue("--ships-only" in cmd and "--only-codes" not in cmd and Path(cmd[cmd.index("--path") + 1]) == proj.resolve())
        with self.assertRaisesRegex(ValueError, "live gen"):
            g9.build_assets_command("godot", proj, sub_dir, proj / "gen")
        with self.assertRaisesRegex(ValueError, "live gen"):
            g9.build_assets_command("godot", proj, sub_dir, g9.DEFAULT_PROJECT_DIR / "gen")

    def test_scan_godot_log_zero_tolerance_on_rc0_and_nonzero(self) -> None:
        clean = "[assets] A4 ship C14s_23\n[assets] ships refreshed: 1 A4 ships\n"
        self.assertTrue(g9.scan_godot_log(clean, 0, required_marker="[assets] ships refreshed:")["ok"])
        self.assertFalse(g9.scan_godot_log(clean, 2)["ok"])
        for bad in (
            'SCRIPT ERROR: Parse Error: Preload file "res://rules/faction_ids.gd" does not exist',
            "Parse Error: Unexpected token",
            "Compile Error: Unknown identifier",
            'ERROR: Failed to load script "res://render/build_assets.gd"',
            "[assets] ships incomplete: failed imports: [C14s_23]",
        ):
            self.assertFalse(g9.scan_godot_log(clean + bad + "\n", 0)["ok"])

    def test_verify_gen_manifest_defaults_scene_files_and_checks_exemptions(self) -> None:
        live = self.root / "live" / "assets" / "ships"
        rows = {
            "C15s_23": _make_ship(live, "C15s_23", fac="corsair", cls="Cruiser", with_companions=True),
            "B16_23": _make_ship(live, "B16_23", fac="chorus", cls="Bio-titan"),
            "B23_51": _make_ship(live, "B23_51", fac="chorus", cls="Squadron"),
            "voidsworn_SF3": _make_ship(live, "voidsworn_SF3", fac="voidsworn", cls="Squadron", wing="fighter"),
            "O1_37": _make_ship(live, "O1_37", fac="hegemony", cls="station"),
        }
        lm = live / "manifest.json"
        _wjson(lm, {"ships": rows})
        codes = list(rows)
        info = g9.prepare_subset_root(codes, live, None, lm, self.root / "stage_gen")
        sub_m, gen_dir = Path(info["subset_manifest_path"]), Path(info["fresh_gen_dir"])
        good = {
            "C15s_23": {"v": 3, "lod_v": 1, "res": "ships/C15s_23.scn", "look_bake": "v4|corsair|ok", "shield": "shields/C15s_23.res", "damage": "damage/C15s_23_damage.scn", "wreck": "wreck/C15s_23_wreck.scn"},
            "B16_23": {"v": 3, "lod_v": 1, "res": "ships/B16_23.scn", "look_bake": "v4|chorus|ok"},
            "B23_51": {"v": 3, "lod_v": 1, "res": "ships/B23_51.scn"},
            "voidsworn_SF3": {"v": 3, "lod_v": 1, "res": "ships/voidsworn_SF3.scn", "look_bake": "v4|voidsworn|ok"},
            "O1_37": {"v": 3, "lod_v": 1, "res": "ships/O1_37.scn"},
        }
        gen_m = gen_dir / "manifest.json"
        _wjson(gen_m, {"ships": good})
        self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, codes)["ok"])  # Default requires built .scn/.res on disk.
        _write_gen_outputs(gen_dir, good)
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, codes, require_sidecars=True)["ok"])

        for label, mutate in (
            ("staged_path_leak", lambda s: s["C15s_23"].__setitem__("res", (self.root / "other_gen" / "ships" / "C15s_23.scn").as_posix())),
            ("missing_look_warship", lambda s: s["C15s_23"].pop("look_bake")),
            ("missing_look_wing_role", lambda s: s["voidsworn_SF3"].pop("look_bake")),
            ("shield_skipped", lambda s: s["C15s_23"].__setitem__("shield_skipped", True)),
            ("missing_shield", lambda s: s["C15s_23"].pop("shield")),
            ("missing_requested", lambda s: s.pop("B16_23")),
            ("extra_code", lambda s: s.__setitem__("H4_11", {"v": 3, "lod_v": 1, "res": "ships/H4_11.scn"})),
            ("missing_lod_v", lambda s: s["C15s_23"].pop("lod_v")),
            ("missing_companion_scn", lambda s: s["C15s_23"].pop("damage")),
        ):
            with self.subTest(case=label):
                copy = json.loads(json.dumps(good))
                mutate(copy)
                _wjson(gen_m, {"ships": copy})
                self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, codes)["ok"])

        no_v4 = json.loads(json.dumps(good))
        for c in ("C15s_23", "B16_23", "voidsworn_SF3"):
            no_v4[c].pop("look_bake")
        no_v4["C15s_23"].pop("shield")
        _wjson(gen_m, {"ships": no_v4})
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, codes, env={"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})["ok"])

    def test_sidecar_and_companion_sha256_mismatches_rejected(self) -> None:
        live = self.root / "live_sc" / "assets" / "ships"
        row = _make_ship(live, "C19_51", fac="corsair", cls="Battle-barge", with_companions=True)
        lm = live / "manifest.json"
        _wjson(lm, {"ships": {"C19_51": row}})
        info = g9.prepare_subset_root(["C19_51"], live, None, lm, self.root / "stage_sc")
        sub_m, ship_d, gen_dir = Path(info["subset_manifest_path"]), Path(info["subset_ships_dir"]) / "C19_51", Path(info["fresh_gen_dir"])
        gen_m = _write_gen_outputs(gen_dir, {"C19_51": {"v": 3, "lod_v": 1, "res": "ships/C19_51.scn", "look_bake": "v4|corsair|ok", "shield": "shields/C19_51.res", "damage": "damage/C19_51_damage.scn", "wreck": "wreck/C19_51_wreck.scn"}})
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, ["C19_51"], require_sidecars=True)["ok"])

        for fname, bad_obj in (
            ("manifest_entry.json", {**row, "files": {**row["files"], "C19_51.glb": {"bytes": 4, "sha256": "0" * 64}}}),
            ("C19_51_export.json", {"code": "C19_51", "files": {**row["files"], "C19_51_base.png": {"bytes": 3, "sha256": "f" * 64}}}),
            ("C19_51_check.json", {"ok": False, "problems": ["stale"], "glb_sha256": "1" * 64}),
        ):
            p = ship_d / fname
            orig = p.read_bytes()
            _wjson(p, bad_obj)
            self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, ["C19_51"])["ok"])
            p.write_bytes(orig)

        dmg = ship_d / "C19_51_damage.glb"
        orig_dmg = dmg.read_bytes()
        dmg.write_bytes(b"tampered-damage")
        self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, ["C19_51"])["ok"])
        dmg.write_bytes(orig_dmg)

    def test_vdc2_offset32_parser_and_cold_cut_path_validation(self) -> None:
        key = "a" * 64
        vpath = self.root / "vdc_ok" / f"{key}.bin"
        vpath.parent.mkdir(parents=True, exist_ok=True)
        raw = _pack_vdc2(key, orig=48211780)
        vpath.write_bytes(raw)
        ok = g9.verify_vdc2_file(vpath, require_zstd_magic=True)
        self.assertTrue(ok["ok"] and (ok["magic"], ok["mode"], ok["orig_size"], ok["zstd_magic"]) == ("VDC2", 2, 48211780, True))

        for name, blob in (("corrupt_ck", bytes([raw[0] ^ 0xFF]) + raw[1:]), ("offset0", raw[32:] + b"\x00" * 32), ("empty_pay", _pack_vdc2(key, comp=b"")), ("wrong_mode", _pack_vdc2(key, mode=0))):
            bp = self.root / name / f"{key}.bin"
            bp.parent.mkdir(parents=True, exist_ok=True)
            bp.write_bytes(blob)
            res = g9.verify_vdc2_file(bp)
            self.assertFalse(res["ok"])
            if name == "offset0":
                self.assertTrue(any("offset 0" in e and "offset 32" in e for e in res["errors"]))

        cenv, cold_dir = g9.cold_cut_env({}), self.root / "cold"
        cold_dir.mkdir()
        self.assertTrue(g9.verify_vdc2_dir(cold_dir, env=cenv)["ok"])
        self.assertTrue(g9.verify_vdc2_dir(cold_dir / "death_cuts", env=cenv)["ok"])
        self.assertFalse(g9.verify_vdc2_dir(self.root / "typo_nonexistent" / "missing" / "death_cuts", env=cenv)["ok"])
        self.assertFalse(g9.verify_vdc2_dir(vpath.parent, env=cenv)["ok"])
        self.assertTrue(g9.verify_vdc2_dir(vpath.parent, env={"VS_DEATH_CUT_DISK": "1"})["ok"])

    def test_run_gate9_build_subprocess_and_cli_fail_closed(self) -> None:
        proj = self.root / "proj"
        live = proj / "assets" / "ships"
        row = _make_ship(live, "C15s_23", fac="hullbreakers", cls="Cruiser", with_companions=True)
        lm = live / "manifest.json"
        _wjson(lm, {"ships": {"C15s_23": row}})
        stub_py = self.root / "godot_stub.py"
        stub_py.write_text(STUB_SCRIPT, encoding="utf-8", newline="\n")

        cold_dir = self.root / "run_cold"
        cold_dir.mkdir()
        res_ok = g9.run_gate9_build(["C15s_23"], live, None, lm, self.root / "run_ok", godot_exe=[sys.executable, str(stub_py)], project_dir=proj, require_sidecars=True, vdc2_target=cold_dir, cold_cut=True)
        self.assertTrue(res_ok["ok"] and res_ok["returncode"] == 0 and Path(res_ok["log_path"]).is_file())

        for flag, rc in (("emit_script_error", 0), ("emit_nonzero", 2)):
            stage = self.root / f"run_{flag}"
            stage.mkdir()
            (stage / flag).write_text("1", encoding="utf-8")
            res = g9.run_gate9_build(["C15s_23"], live, None, lm, stage, godot_exe=[sys.executable, str(stub_py)], project_dir=proj)
            self.assertFalse(res["ok"])
            self.assertEqual(res["returncode"], rc)

        wrapper = self.root / ("godot_stub.bat" if os.name == "nt" else "godot_stub.sh")
        wrapper.write_text(f'@echo off\n"{sys.executable}" "{stub_py}" %*\n' if os.name == "nt" else f'#!/bin/sh\n"{sys.executable}" "{stub_py}" "$@"\n', encoding="utf-8")
        if os.name != "nt":
            wrapper.chmod(0o755)
        cli = lambda args: subprocess.run([sys.executable, str(PC_DIR / "gate9_verify.py"), *args], capture_output=True, text=True)
        cli_stage = self.root / "cli_run_stage"
        self.assertEqual(cli(["run", "--codes", "C15s_23", "--live-ships", str(live), "--live-manifest", str(lm), "--out-root", str(cli_stage), "--godot-exe", str(wrapper), "--project-dir", str(proj), "--vdc2", str(cold_dir), "--cold-cut"]).returncode, 0)
        base_all = ["verify-all", "--log", str(cli_stage / "build_assets.log"), "--exit-code", "0", "--gen-manifest", str(cli_stage / "gen" / "manifest.json"), "--subset-manifest", str(cli_stage / "ships" / "manifest.json"), "--codes", "C15s_23"]
        self.assertEqual(cli(base_all).returncode, 1)
        self.assertEqual(cli([*base_all, "--skip-vdc2"]).returncode, 0)


if __name__ == "__main__":
    unittest.main()
