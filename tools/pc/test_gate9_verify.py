"""Pure-CPU unit tests for tools/pc/gate9_verify.py (no Godot, Blender, or GPU required)."""
from __future__ import annotations

import hashlib
import json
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


def _make_ship(root: Path, code: str, *, fac: str = "corsair", cls: str = "Cruiser", wing: str = "", glb: bytes = b"glTF", tex: bytes = b"png") -> dict:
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
    return entry


def _pack_vdc2(key: str, comp: bytes = g9.ZSTD_FRAME_MAGIC + b"\x01\x02", orig: int = 1024, mode: int = g9.VDC2_COMP_MODE_ZSTD) -> bytes:
    payload = struct.pack("<4sIq", g9.VDC2_MAGIC, mode, orig) + comp
    return hashlib.sha256(key.encode("ascii") + payload).digest() + payload


class Gate9VerifyTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def test_prepare_subset_root_and_command_guardrails(self) -> None:
        proj = self.root / "godot"
        live = proj / "assets" / "ships"
        cand = self.root / "cand"
        rows = {
            "C15s_23": _make_ship(live, "C15s_23", fac="corsair", cls="Cruiser"),
            "V17_37": _make_ship(live, "V17_37", fac="voidsworn", cls="Battleship"),
            "voidsworn_SF3": _make_ship(live, "voidsworn_SF3", fac="voidsworn", cls="Squadron", wing="fighter"),
            "B23_51": _make_ship(live, "B23_51", fac="chorus", cls="Squadron"),
        }
        c14 = _make_ship(cand, "C14s_23", fac="corsair", cls="Destroyer", glb=b"new-c14")
        rows["C14s_23"] = {"faction": "corsair", "cls": "Destroyer", "files": c14["files"]}
        lm = live / "manifest.json"
        _wjson(lm, {"ships": rows})

        info = g9.prepare_subset_root(["C14s_23", "C15s_23", "voidsworn_SF3", "B23_51"], live, {"C14s_23": cand / "C14s_23"}, lm, self.root / "stage")
        sub_dir, gen_dir = Path(info["subset_ships_dir"]), Path(info["fresh_gen_dir"])
        self.assertEqual(sorted(p.name for p in sub_dir.iterdir() if p.is_dir()), ["B23_51", "C14s_23", "C15s_23", "voidsworn_SF3"])
        self.assertFalse((sub_dir / "V17_37").exists())
        self.assertTrue(gen_dir.is_dir() and not any(gen_dir.iterdir()))
        sub_doc = json.loads(Path(info["subset_manifest_path"]).read_text(encoding="utf-8"))
        self.assertEqual((sub_doc["ships"]["C14s_23"]["faction"], sub_doc["ships"]["C14s_23"]["cls"]), ("corsair", "Destroyer"))
        self.assertEqual(sub_doc["ships"]["voidsworn_SF3"]["wing_role"], "fighter")
        self.assertNotIn("wing_role", sub_doc["ships"]["B23_51"])

        cmd = info["command"]
        self.assertIn("--ships-only", cmd)
        self.assertNotIn("--only-codes", cmd)
        self.assertEqual((cmd[cmd.index("--ships") + 1], cmd[cmd.index("--gen") + 1]), (sub_dir.as_posix(), gen_dir.as_posix()))
        with self.assertRaisesRegex(ValueError, "live gen"):
            g9.build_assets_command("godot", proj, sub_dir, proj / "gen")
        with self.assertRaisesRegex(ValueError, "refusing to copy staged"):
            g9.assert_no_staged_scene_copy(gen_dir, proj / "gen")
        with self.assertRaisesRegex(ValueError, "must be empty"):
            g9.prepare_subset_root(["C15s_23"], live, None, lm, self.root / "stage")

    def test_scan_godot_log_zero_tolerance_on_rc0_and_nonzero(self) -> None:
        clean = "[assets] A4 ship C14s_23\n[assets] ships refreshed: 1 A4 ships\n"
        self.assertTrue(g9.scan_godot_log(clean, 0, required_marker="[assets] ships refreshed:")["ok"])
        self.assertFalse(g9.scan_godot_log(clean, 2)["ok"])
        self.assertFalse(g9.scan_godot_log("done\n", 0, required_marker="[assets] ships refreshed:")["ok"])
        for bad in (
            'SCRIPT ERROR: Parse Error: Preload file "res://rules/faction_ids.gd" does not exist',
            "Parse Error: Unexpected token",
            "Compile Error: Unknown identifier",
            'ERROR: Failed to load script "res://render/build_assets.gd"',
            "[assets] ships incomplete: failed imports: [C14s_23]",
        ):
            with self.subTest(bad=bad):
                r = g9.scan_godot_log(clean + bad + "\n", 0)
                self.assertFalse(r["ok"])
                self.assertTrue(r["matched_lines"])

    def test_verify_gen_manifest_coverage_look_shield_and_exemptions(self) -> None:
        live = self.root / "live" / "assets" / "ships"
        rows = {
            "C15s_23": _make_ship(live, "C15s_23", fac="corsair", cls="Cruiser"),
            "B16_23": _make_ship(live, "B16_23", fac="chorus", cls="Bio-titan"),
            "B23_51": _make_ship(live, "B23_51", fac="chorus", cls="Squadron"),
            "voidsworn_SF3": _make_ship(live, "voidsworn_SF3", fac="voidsworn", cls="Squadron", wing="fighter"),
            "O1_37": _make_ship(live, "O1_37", fac="hegemony", cls="station"),
        }
        lm = live / "manifest.json"
        _wjson(lm, {"ships": rows})
        codes = list(rows)
        info = g9.prepare_subset_root(codes, live, None, lm, self.root / "stage_gen")
        sub_m, gen_m = Path(info["subset_manifest_path"]), Path(info["fresh_gen_dir"]) / "manifest.json"
        good = {
            "C15s_23": {"v": 3, "lod_v": 1, "res": "ships/C15s_23.scn", "look_bake": "v4|corsair|ok", "shield": "shields/C15s_23.res"},
            "B16_23": {"v": 3, "lod_v": 1, "res": "ships/B16_23.scn", "look_bake": "v4|chorus|ok"},
            "B23_51": {"v": 3, "lod_v": 1, "res": "ships/B23_51.scn"},
            "voidsworn_SF3": {"v": 3, "lod_v": 1, "res": "ships/voidsworn_SF3.scn", "look_bake": "v4|voidsworn|ok"},
            "O1_37": {"v": 3, "lod_v": 1, "res": "ships/O1_37.scn"},
        }
        _wjson(gen_m, {"ships": good})
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, codes, require_sidecars=True)["ok"])

        mutations = [
            ("missing_look_warship", lambda s: s["C15s_23"].pop("look_bake")),
            ("missing_look_wing_role", lambda s: s["voidsworn_SF3"].pop("look_bake")),
            ("shield_skipped", lambda s: s["C15s_23"].__setitem__("shield_skipped", True)),
            ("missing_shield_on_shielded", lambda s: s["C15s_23"].pop("shield")),
            ("missing_requested_code", lambda s: s.pop("B16_23")),
            ("unexpected_extra_code", lambda s: s.__setitem__("H4_11", {"v": 3, "lod_v": 1, "res": "ships/H4_11.scn"})),
            ("missing_lod_v", lambda s: s["C15s_23"].pop("lod_v")),
            ("bool_v_rejected", lambda s: s["C15s_23"].__setitem__("v", True)),
        ]
        for label, mutate in mutations:
            with self.subTest(case=label):
                copy = json.loads(json.dumps(good))
                mutate(copy)
                _wjson(gen_m, {"ships": copy})
                self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, codes)["ok"])

        # Env overrides at build_assets.gd:1146-1163 preserve opt-out behavior when explicitly passed.
        no_v4 = json.loads(json.dumps(good))
        no_v4["C15s_23"].pop("look_bake")
        no_v4["C15s_23"].pop("shield")
        no_v4["B16_23"].pop("look_bake")
        no_v4["voidsworn_SF3"].pop("look_bake")
        _wjson(gen_m, {"ships": no_v4})
        self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, codes)["ok"])
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, codes, env={"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})["ok"])

    def test_sidecar_sha256_mismatches_rejected(self) -> None:
        live = self.root / "live_sc" / "assets" / "ships"
        row = _make_ship(live, "C19_51", fac="corsair", cls="Battle-barge")
        lm = live / "manifest.json"
        _wjson(lm, {"ships": {"C19_51": row}})
        info = g9.prepare_subset_root(["C19_51"], live, None, lm, self.root / "stage_sc")
        sub_m, ship_d, gen_m = Path(info["subset_manifest_path"]), Path(info["subset_ships_dir"]) / "C19_51", Path(info["fresh_gen_dir"]) / "manifest.json"
        _wjson(gen_m, {"ships": {"C19_51": {"v": 3, "lod_v": 1, "res": "ships/C19_51.scn", "look_bake": "v4|corsair|ok", "shield": "shields/C19_51.res"}}})
        self.assertTrue(g9.verify_gen_manifest(gen_m, sub_m, ["C19_51"], require_sidecars=True)["ok"])

        for fname, bad_obj in (
            ("manifest_entry.json", {**row, "files": {**row["files"], "C19_51.glb": {"bytes": 4, "sha256": "0" * 64}}}),
            ("C19_51_export.json", {"code": "C19_51", "files": {**row["files"], "C19_51_base.png": {"bytes": 3, "sha256": "f" * 64}}}),
            ("C19_51_export.json", {}),
            ("C19_51_check.json", {"ok": False, "problems": ["stale"], "glb_sha256": "1" * 64}),
        ):
            with self.subTest(sidecar=fname, empty=(not bad_obj)):
                p = ship_d / fname
                orig = p.read_bytes()
                _wjson(p, bad_obj)
                self.assertFalse(g9.verify_gen_manifest(gen_m, sub_m, ["C19_51"])["ok"])
                p.write_bytes(orig)

    def test_vdc2_offset32_parser_and_cold_cut_proof(self) -> None:
        key = "a" * 64
        vpath = self.root / "vdc_ok" / f"{key}.bin"
        vpath.parent.mkdir(parents=True, exist_ok=True)
        raw = _pack_vdc2(key, orig=48211780)
        vpath.write_bytes(raw)
        ok = g9.verify_vdc2_file(vpath, require_zstd_magic=True)
        self.assertTrue(ok["ok"], ok["errors"])
        self.assertEqual((ok["magic"], ok["mode"], ok["orig_size"], ok["zstd_magic"]), ("VDC2", 2, 48211780, True))

        bad_cases = {
            "corrupt_checksum": bytes([raw[0] ^ 0xFF]) + raw[1:],
            "offset0_magic": raw[32:] + b"\x00" * 32,
            "empty_payload": _pack_vdc2(key, comp=b""),
            "wrong_mode": _pack_vdc2(key, mode=0),
            "zero_orig_size": _pack_vdc2(key, orig=0),
        }
        for name, blob in bad_cases.items():
            with self.subTest(case=name):
                bp = self.root / name / f"{key}.bin"
                bp.parent.mkdir(parents=True, exist_ok=True)
                bp.write_bytes(blob)
                res = g9.verify_vdc2_file(bp)
                self.assertFalse(res["ok"])
                if name == "offset0_magic":
                    self.assertTrue(any("offset 0" in e and "offset 32" in e for e in res["errors"]))

        cold_dir = self.root / "cold"
        cold_dir.mkdir()
        cenv = g9.cold_cut_env({})
        self.assertTrue(g9.verify_vdc2_dir(cold_dir, env=cenv)["ok"])
        self.assertFalse(g9.verify_vdc2_dir(vpath.parent, env=cenv)["ok"])
        self.assertTrue(g9.verify_vdc2_dir(vpath.parent, env={"VS_DEATH_CUT_DISK": "1"})["ok"])

    def test_cli_exit_codes_zero_on_pass_and_one_on_fail(self) -> None:
        ok_log, bad_log = self.root / "ok.log", self.root / "bad.log"
        ok_log.write_text("[assets] ships refreshed: 1 A4 ships\n", encoding="utf-8")
        bad_log.write_text("[assets] ships refreshed: 1 A4 ships\nSCRIPT ERROR: Parse Error: boom\n", encoding="utf-8")
        run = lambda args: subprocess.run([sys.executable, str(PC_DIR / "gate9_verify.py"), *args], capture_output=True, text=True)
        self.assertEqual(run(["scan-log", "--log", str(ok_log), "--exit-code", "0"]).returncode, 0)
        self.assertEqual(run(["scan-log", "--log", str(bad_log), "--exit-code", "0"]).returncode, 1)

        live = self.root / "cli_live" / "assets" / "ships"
        row = _make_ship(live, "C15s_23", fac="hullbreakers", cls="Cruiser")
        lm = live / "manifest.json"
        _wjson(lm, {"ships": {"C15s_23": row}})
        stage = self.root / "cli_stage"
        self.assertEqual(run(["prepare", "--codes", "C15s_23", "--live-ships", str(live), "--live-manifest", str(lm), "--out-root", str(stage)]).returncode, 0)
        gen_m = stage / "gen" / "manifest.json"
        _wjson(gen_m, {"ships": {"C15s_23": {"v": 3, "lod_v": 1, "res": "ships/C15s_23.scn", "look_bake": "v4|corsair|ok", "shield": "shields/C15s_23.res"}}})
        (stage / "gen" / "ships").mkdir(parents=True, exist_ok=True)
        (stage / "gen" / "shields").mkdir(parents=True, exist_ok=True)
        (stage / "gen" / "ships" / "C15s_23.scn").write_text("scn", encoding="utf-8")
        (stage / "gen" / "shields" / "C15s_23.res").write_text("res", encoding="utf-8")
        cold_dir = self.root / "cli_cold"
        cold_dir.mkdir()
        all_args = [
            "verify-all", "--log", str(ok_log), "--exit-code", "0", "--required-marker", "[assets] ships refreshed:",
            "--gen-manifest", str(gen_m), "--subset-manifest", str(stage / "ships" / "manifest.json"),
            "--codes", "C15s_23", "--vdc2", str(cold_dir), "--cold-cut", "--require-sidecars", "--require-scene-files",
        ]
        self.assertEqual(run(all_args).returncode, 0)
        self.assertEqual(run([*all_args[:2], str(bad_log), *all_args[3:]]).returncode, 1)


if __name__ == "__main__":
    unittest.main()
