"""CPU-only contracts and failure tests. Never starts Blender or nvidia-smi."""
import ast
import contextlib
import io
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import colab_bake_runner as bake

HERE = Path(__file__).resolve().parent
PIN = "a" * 40
NAME, CODE = "voidsworn_S10", "V16_37"
TARGETS = {NAME: CODE}


def fixture_glb(path, images=()):
    doc = json.dumps({"asset": {"version": "2.0"}, "images": [{"uri": i} for i in images]}).encode()
    doc += b" " * (-len(doc) % 4)
    path.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20 + len(doc), len(doc), b"JSON") + doc)


class Tests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.inputs = self.root / "inputs"
        self.out = self.root / "results"
        self.src = self.root / "export"
        self.inputs.mkdir()
        self.src.mkdir()
        self.enterContext(contextlib.redirect_stdout(io.StringIO()))

    def test_notebook(self):
        nb = bake.read(HERE / "voidsworn_a100_bulk_bake.ipynb")
        self.assertEqual((nb["nbformat"], nb["nbformat_minor"], len(nb["cells"])), (4, 5, 6))
        self.assertEqual(len({c["id"] for c in nb["cells"]}), 6)
        self.assertEqual(nb["metadata"]["kernelspec"]["language"], "python")
        for i, (cell, token) in enumerate(zip(nb["cells"], (
                "nvidia-smi", "sha256", "userdata.get", "--dry-run", "START_BAKE = False", "--verify"))):
            self.assertEqual(cell["cell_type"], "code")
            self.assertIsNone(cell["execution_count"])
            self.assertEqual(cell["outputs"], [])
            self.assertIsInstance(cell["metadata"], dict)
            source = "".join(cell["source"])
            compile(source, f"cell {i+1}", "exec")
            self.assertIn(token, source)
        setup = "".join(nb["cells"][1]["source"])
        ci = (bake.ROOT / ".github/actions/setup-blender/action.yml").read_text(encoding="utf-8")
        self.assertIn(re.search("[a-f0-9]{64}", ci).group(), setup)
        self.assertIn("blender-4.5.14-linux-x64.tar.xz", setup)
        checkout = "".join(nb["cells"][2]["source"])
        self.assertIn('userdata.get("GITHUB_TOKEN")', checkout)
        self.assertIn("--detach", checkout)
        self.assertNotIn("@github.com", checkout)

    def cli(self, *args):
        return subprocess.run([sys.executable, "-B", str(HERE / "colab_bake_runner.py"),
                               "--out-dir", str(self.out), *args], capture_output=True, text=True)

    def test_dry_run_all_and_selection(self):
        head = bake.git("rev-parse", "HEAD")
        result = self.cli("--dry-run", "--faction", "all", "--inputs", str(self.inputs), "--pin", head)
        self.assertEqual(result.returncode, 0, result.stderr)
        ships = bake.discover()
        paths = [p for p in (bake.RC / "ships").glob("*.json") if not p.stem.startswith("_")]
        sheets = {p.stem for p in paths if bake.read(p).get("sheet")}
        self.assertEqual(sheets - set(ships), {"voidsworn_S9"})
        self.assertGreaterEqual(len(ships), 45)
        self.assertEqual(len(set(ships.values())), len(ships))
        self.assertEqual(set(re.findall(r"^TODO (\w+) ", result.stdout, re.M)), set(ships))
        self.assertEqual(set(ships), set().union(*(bake.select(f, "") for f in bake.FACTIONS)))
        self.assertEqual(bake.select("voidsworn", "V14_23"), {"voidsworn_S9O": "V14_23"})
        self.assertEqual(bake.select("all", "corsair_A17, V16_37"), {"corsair_A17": "C15s_23", **TARGETS})
        self.assertRaises(ValueError, bake.select, "chorus", NAME)
        self.assertRaises(ValueError, bake.select, "all", "missing")
        self.assertNotEqual(self.cli("--dry-run", "--pin", "123").returncode, 0)
        self.assertNotEqual(self.cli("--dry-run", "--pin", PIN).returncode, 0)
        self.assertFalse(self.out.exists())

    def test_all_stage_commands(self):
        for name, code in bake.discover().items():
            path = bake.RC / "ships" / (name + ".json")
            recipe = bake.read(path)
            self.assertTrue((bake.ROOT / recipe["concept"]).is_file())
            sheet = bake.BL / "build_sheets/ships" / (recipe["sheet"] + ".py")
            ast.parse(sheet.read_text(encoding="utf-8-sig"))
            ref = self.inputs / (name + "_trellis.glb")
            steps = list(bake.ship_steps(name, self.root, ref))
            self.assertEqual(sorted({s.stage for s in steps}), list(range(1, 8)))
            commands = {s.label: s.argv for s in steps}
            for step in steps:
                for arg in step.argv:
                    if arg.endswith(".py"):
                        self.assertTrue(Path(arg).is_file(), arg)
                if "-P" in step.argv:
                    self.assertIn("--python-exit-code", step.argv)
                    self.assertIn("--", step.argv)
            self.assertIn(str(bake.R / "bake_sheet.py"), commands["bake"])
            self.assertEqual(commands["bake"][-4:], ["none", recipe["cell"], str(recipe.get("bake_res", 4096)), "64"])
            self.assertIn(str(bake.R / "export3.py"), commands["lod"])
            self.assertIn(str(bake.RC / "export7.py"), commands["export"])
            self.assertEqual(commands["export_check"][-4:],
                             [str(bake.RC / "check_export.py"), str(path), str(self.root / "export" / code),
                              f"src={self.root}"])
            self.assertIn("export_selftest", commands)
            self.assertIn("b0dump", commands)
            cached = list(bake.ship_steps(name, self.root, ref.with_suffix(".npz")))
            self.assertNotIn("b0dump", [s.label for s in cached])
            self.assertEqual(cached[1].argv[-1], str(self.root / "b0.npz"))

    def test_station_contract(self):
        result = self.cli("--dry-run", "--faction", "station", "--inputs", str(self.inputs))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("2048px", result.stdout)
        t2, small, check = bake.station_steps(self.root)
        self.assertTrue(t2.gpu and small.gpu)
        self.assertIn(str(bake.KIT / "production.py"), t2.argv)
        self.assertNotIn("--t2-glb", t2.argv)
        self.assertNotIn("--reuse-tiles", t2.argv + small.argv)
        self.assertRegex((bake.KIT / "production.py").read_text(encoding="utf-8"), r"(?m)^RES = 2048$")
        self.assertIn(str(bake.KIT / "outpost_production.py"), small.argv)
        self.assertEqual(small.argv[-2:], ["--t2-glb", str(self.root / "t2/station_T2.glb")])
        self.assertEqual(check.argv[-5:], [str(bake.KIT / "production_check.py"), str(self.root / "t2"),
                                           "--outpost", str(self.root / "outpost"), "--selftest"])
        if "--outpost" not in (bake.KIT / "production_check.py").read_text(encoding="utf-8"):
            self.assertIn("BLOCKED Pin main after PR #3684", result.stdout)
        for code, file in (("station_T2", "production_manifest"), ("station_outpost", "outpost_manifest")):
            fixture_glb(self.src / (code + ".glb"))
            bake.atomic_json(self.src / (file + ".json"), dict(
                code=code, maps={"resolution": 2048}, tiles={"sha256": bake.digest(self.src / "station_T2.glb")}))
        keys = [f"material{i}" for i in range(18)]
        check_path = self.src / "production_checks.json"
        report = {"pass": True, "outpost": {"finish": dict.fromkeys(keys), "identical_albedos": keys}}
        bake.atomic_json(check_path, report)
        bake.validate_station(self.src)
        keys[-1] = keys[0]
        bake.atomic_json(check_path, report)
        self.assertRaises(ValueError, bake.validate_station, self.src)

    def fixture(self):
        texture = CODE + "_base.png"
        (self.src / texture).write_bytes(b"test map")
        fixture_glb(self.src / (CODE + ".glb"), [texture])
        files = {p.name: dict(bytes=p.stat().st_size, sha256=bake.digest(p)) for p in self.src.iterdir()}
        entry = dict(files=files, hardpoints={}, pc_path=f"godot/assets/ships/{CODE}/")
        bake.atomic_json(self.src / "manifest_entry.json", entry)
        bake.atomic_json(self.src / (CODE + "_check.json"), dict(ok=True, problems=[], hardpoints={}))
        bake.atomic_json(self.src / (CODE + "_export.json"), dict(ship=NAME, code=CODE, unbaked=False, manifest=entry))
        bake.atomic_json(self.src / "timings.json", {"bake": 2})
        (self.src / "contact.png").write_bytes(b"proof")
        (self.src / "log_export_check.txt").write_text("PASS")
        done = bake.save_result(self.out, NAME, CODE, PIN, "A100", list(self.src.iterdir()), {"ref": "b"*64})
        bake.write_run(self.out, PIN, TARGETS, {NAME: done})
        return self.out / NAME

    def test_resume_verify_and_corruption(self):
        folder = self.fixture()
        before = {p: p.stat().st_mtime_ns for p in self.out.rglob("*")}
        result = self.cli("--verify")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(before, {p: p.stat().st_mtime_ns for p in self.out.rglob("*")})
        done, blocked = bake.plan(self.out, PIN, TARGETS, self.inputs)
        self.assertEqual(list(done), [NAME])
        self.assertFalse(blocked)
        self.assertRaises(ValueError, bake.plan, self.out, "c"*40, TARGETS, self.inputs)
        self.assertRaises(ValueError, bake.plan, self.out, PIN, {"other": CODE}, self.inputs)
        p = folder / (CODE + "_base.png")
        p.write_bytes(b"bad data")
        self.assertFalse(bake.plan(self.out, PIN, TARGETS, self.inputs)[0])
        self.assertNotEqual(self.cli("--verify").returncode, 0)
        self.assertRaises(ValueError, bake.validate_ship, folder, NAME, CODE)
        p.write_bytes(b"test map")
        (folder / ".done.json").write_text("{")
        self.assertFalse(bake.plan(self.out, PIN, TARGETS, self.inputs)[0])
        self.assertNotEqual(self.cli("--verify").returncode, 0)

    def test_manifest_tampering_and_interrupt(self):
        folder = self.fixture()
        path = self.out / "run_manifest.json"
        record = bake.read(path)
        record["completed"][NAME]["sha256"]["contact.png"] = "0"*64
        bake.atomic_json(path, record)
        self.assertRaises(ValueError, bake.verify, self.out)
        bake.write_run(self.out, PIN, TARGETS, {})
        self.assertRaises(ValueError, bake.verify, self.out)
        # Simulate a disconnect between .done.json and the run manifest.
        done, _ = bake.plan(self.out, PIN, TARGETS, self.inputs)
        bake.write_run(self.out, PIN, TARGETS, done)
        bake.verify(self.out)
        (folder / "manifest_entry.json").unlink()
        self.assertFalse(bake.plan(self.out, PIN, TARGETS, self.inputs)[0])

    def test_fully_resumed_run_never_probes_gpu(self):
        self.out = self.root / "voidsworn_bakes/one"
        self.fixture()
        args = ["runner", "--pin", PIN, "--out-dir", str(self.out), "--ships", NAME]
        with patch.object(bake, "DRIVE", self.root), patch.object(sys, "argv", args), \
                patch.object(bake, "git", side_effect=[PIN, ""]), patch.object(bake, "hardware") as probe, \
                patch.object(bake, "build") as build:
            bake.main()
            probe.assert_not_called()
            build.assert_not_called()

    def test_prepare_only_needed_inputs(self):
        vt = self.root / "Downloads/voidsworn_test"
        recipe = vt / "recipe/hegemony_HB1"
        recipe.mkdir(parents=True)
        (recipe / "b0.npz").write_bytes(b"reference")
        (vt / "bakeoff").mkdir()
        fixture_glb(vt / "bakeoff" / (NAME + "_trellis.glb"))
        cruiser = vt / "build/godot/assets/ships/C15s_23"
        cruiser.mkdir(parents=True)
        fixture_glb(cruiser / "C15s_23.glb", ["base.jpg"])
        (cruiser / "base.jpg").write_bytes(b"base")
        (cruiser / "other.jpg").write_bytes(b"unrelated")
        dest = self.root / "new"
        with patch.object(Path, "home", return_value=self.root):
            bake.prepare_inputs(dest)
            self.assertRaises(FileExistsError, bake.prepare_inputs, dest)
        self.assertEqual(bake.reference(dest, NAME).suffix, ".glb")
        self.assertEqual(bake.reference(dest, "hegemony_HF1D").name, "hegemony_HB1_b0.npz")
        self.assertEqual({p.name for p in (dest / "C15s_23").iterdir()}, {"base.jpg", "C15s_23.glb"})
        self.assertTrue((cruiser / "other.jpg").exists())

    def test_atomic_marker_and_paths(self):
        marker = self.root / ".done.json"
        bake.atomic_json(marker, {"old": True})
        with patch.object(bake.os, "replace", side_effect=OSError("interrupted")):
            self.assertRaises(OSError, bake.atomic_json, marker, {"new": True})
        self.assertEqual(bake.read(marker), {"old": True})
        self.assertEqual(list(self.root.glob("*.tmp")), [])
        for bad in ("../outside", "C:drive", "x/y", r"..\outside", ".git", "x:stream"):
            self.assertRaises(ValueError, bake.safe_file, self.root, bad)

    def test_device_and_shader_failures(self):
        for text in ("Cycles device: CPU", "Cycles device: CUDA (T4)\nshader compilation failed"):
            def stub(*args, stdout, **kwargs):
                stdout.write(text.encode())
                return subprocess.CompletedProcess([], 0)
            with patch.object(subprocess, "run", side_effect=stub):
                self.assertRaises(ValueError, bake.run_steps, [bake.Step(5, "bake", ["stub"], gpu=True)],
                                  self.root, NAME)

    def test_windows_launchers(self):
        for p in HERE.glob("*.bat"):
            raw = p.read_bytes()
            self.assertIn(b"\r\n", raw)
            self.assertNotIn(b"\n", raw.replace(b"\r\n", b""))
            self.assertIn(b"-I -B", raw)
        verifier = (HERE / "SYNC_FROM_DRIVE_CHECK.bat").read_text()
        self.assertIn("--verify", verifier)
        self.assertNotIn("build", verifier.lower())


if __name__ == "__main__":
    result = unittest.main(verbosity=2, exit=False).result
    if not result.wasSuccessful():
        sys.exit(1)
    print(f"PASS {result.testsRun} CPU-only checks, {len(bake.discover())} active recipes plus the station pair")
