"""CPU-only contracts and failure tests. Never starts Blender or nvidia-smi."""
import ast
import contextlib
import io
import json
import os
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
    # Distinct, self-contained triangle meshes for the two station reports.
    vertices = struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0)
    model = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}],
             "nodes": [{"name": path.stem, "mesh": 0}],
             "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}],
             "buffers": [{"byteLength": len(vertices)}],
             "bufferViews": [{"buffer": 0, "byteLength": len(vertices)}],
             "accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
                            "min": [0, 0, 0], "max": [1, 1, 0]}]}
    if images:
        model["images"] = [{"uri": i} for i in images]
    doc = json.dumps(model).encode()
    doc += b" " * (-len(doc) % 4)
    binary = struct.pack("<I4s", len(vertices), b"BIN\0") + vertices
    header = struct.pack("<4sIII4s", b"glTF", 2, 20 + len(doc) + len(binary), len(doc), b"JSON")
    path.write_bytes(header + doc + binary)


class Tests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.inputs = self.root / "inputs"
        self.out = self.root / "voidsworn_bakes/one"
        self.src = self.root / "export"
        self.inputs.mkdir()
        self.src.mkdir()
        self.output = self.enterContext(contextlib.redirect_stdout(io.StringIO()))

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
        self.assertTrue(all(t in setup for t in ("blender-4.5.14-linux-x64.tar.xz", 'Path("/content/blender-4.5.14")',
                        '(home / "blender").is_file()', 'home / "4.5/python/bin/python3.11"', '"Pillow==13.0.0", "scipy==1.17.1"')))
        self.assertFalse("mkdtemp" in setup or '.glob("python3.*")' in setup or any("numpy" in ln for ln in setup.splitlines() if "pip" in ln and "install" in ln))
        checkout = "".join(nb["cells"][2]["source"])
        self.assertIn('userdata.get("GITHUB_TOKEN")', checkout)
        # The repository is public: a missing or blocked secret clones anonymously instead of stopping the run.
        self.assertIn("except Exception", checkout)
        self.assertNotIn("raise RuntimeError(\"Allow this notebook", checkout)
        self.assertIn("headers=headers", checkout)
        self.assertIn("--detach", checkout)
        self.assertNotIn("@github.com", checkout)

        self.assertIn("STRICT = True", checkout)
        self.assertIn('PURPOSE = "review" #@param ["review","final"]', checkout)
        self.assertIn('cmd += ["--purpose", PURPOSE]', checkout)
        self.assertIn('cmd.append("--strict")', checkout)
        self.assertIn('BAKE_RES = "" #@param', checkout)
        self.assertIn('if BAKE_RES.strip() and STRICT:', checkout)
        self.assertIn('cmd += ["--bake-res", BAKE_RES.strip()]', checkout)
        vcell = "".join(nb["cells"][5]["source"])
        self.assertTrue(all(t in checkout for t in ("requests.HTTPError", "status_code != 403", "--is-ancestor")) and all(t in vcell for t in ('PARTIAL = False #@param {type:"boolean"}', '"--partial"', "~30 s")))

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
        self.assertNotIn("BLOCKED", result.stdout)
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

    def station_inputs(self):
        # This toolkit branch predates #3684. Exercise the merged scripts until
        # they are part of the checkout, without importing Blender or editing it.
        if "--outpost" not in (bake.KIT / "production_check.py").read_text(encoding="utf-8"):
            kit = self.root / "station_kit"
            kit.mkdir()
            for script in ("production.py", "outpost_production.py", "production_check.py"):
                path = (bake.KIT / script).relative_to(bake.ROOT).as_posix()
                (kit / script).write_bytes(subprocess.check_output(["git", "show", "origin/main:" + path],
                                                                  cwd=bake.ROOT))
            self.enterContext(patch.object(bake, "KIT", kit))
        cruiser = self.inputs / bake.CRUISER
        cruiser.mkdir()
        fixture_glb(cruiser / (bake.CRUISER + ".glb"), ["base.jpg"])
        (cruiser / "base.jpg").write_bytes(b"cruiser map")
        return cruiser

    def test_station_contract(self):
        self.station_inputs()
        with patch.object(sys, "argv", ["runner", "--dry-run", "--faction", "station",
                                       "--inputs", str(self.inputs), "--out-dir", str(self.out)]):
            bake.main()
        self.assertIn("TODO station station fresh 2048px GPU coupons", self.output.getvalue())
        self.assertIn("1 selected, 0 complete, 1 remaining, 0 blocked", self.output.getvalue())
        self.assertNotIn("BLOCKED", self.output.getvalue())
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

    def station_fixture(self):
        for code, file in (("station_T2", "production_manifest"), ("station_outpost", "outpost_manifest")):
            fixture_glb(self.src / (code + ".glb"))
            data = dict(code=code, maps={"resolution": 2048})
            if code == "station_outpost":
                data["tiles"] = {"sha256": bake.digest(self.src / "station_T2.glb")}
            bake.atomic_json(self.src / (file + ".json"), data)
        keys = [f"material{i}" for i in range(18)]
        report = {"pass": True, "glb_sha256": bake.digest(self.src / "station_T2.glb"),
                  "outpost": {"finish": dict.fromkeys(keys), "identical_albedos": keys,
                              "glb_sha256": bake.digest(self.src / "station_outpost.glb")}}
        bake.atomic_json(self.src / "production_checks.json", report)
        bake.atomic_json(self.src / "timings.json", {"station_T2": 2})
        return report

    def test_station_reports(self):
        report = self.station_fixture()
        bake.validate_station(self.src)
        check_path = self.src / "production_checks.json"
        for code, section in (("station_T2", report), ("station_outpost", report["outpost"])):
            actual = section["glb_sha256"]
            for value in ("0" * 64, None):
                with self.subTest(code=code, value=value):
                    if value is None:
                        del section["glb_sha256"]
                    else:
                        section["glb_sha256"] = value
                    bake.atomic_json(check_path, report)
                    with self.assertRaisesRegex(ValueError, "glb_sha256 for " + code):
                        bake.validate_station(self.src)
            section["glb_sha256"] = actual
        keys = report["outpost"]["identical_albedos"]
        keys[-1] = keys[0]
        bake.atomic_json(check_path, report)
        with self.assertRaisesRegex(ValueError, "18 identical"):
            bake.validate_station(self.src)

    def test_station_resume_checks_cruiser_maps(self):
        cruiser = self.station_inputs()
        self.station_fixture()
        targets = {"station": "station"}
        refs = {p.name: bake.digest(p) for p in cruiser.iterdir()}
        row = bake.save_result(self.out, "station", "station", PIN, "A100", list(self.src.iterdir()), refs)
        bake.write_run(self.out, PIN, targets, {"station": row}, {"station": refs})
        bake.verify(self.out)
        self.assertEqual(bake.plan(self.out, PIN, targets, self.inputs), ({"station": row}, {}, {"station": refs}))
        (cruiser / "base.jpg").write_bytes(b"changed map")
        with self.assertRaisesRegex(ValueError, "Changed inputs for station"):
            bake.plan(self.out, PIN, targets, self.inputs)
        self.assertNotEqual(self.cli("--verify", "--inputs", str(self.inputs)).returncode, 0)

    def fake_build(self, name, code, inputs, job, expected=None, bake_res=None):
        _, refs = bake.fingerprint(name, inputs)
        texture = code + "_base.png"
        (job / texture).write_bytes(b"test map")
        fixture_glb(job / (code + ".glb"), [texture])
        files = {p.name: dict(bytes=p.stat().st_size, sha256=bake.digest(p)) for p in job.iterdir()}
        entry = dict(files=files, hardpoints={}, pc_path=f"godot/assets/ships/{code}/")
        bake.atomic_json(job / "manifest_entry.json", entry)
        bake.atomic_json(job / (code + "_check.json"), dict(ok=True, problems=[], hardpoints={}))
        bake.atomic_json(job / (code + "_export.json"), dict(ship=name, code=code, unbaked=False, manifest=entry))
        if "reference_mode" in refs:
            timings = {"b0dump": 1, "bake": 2}
            (job / "log_b0dump.txt").write_text("[sil] dumped\n", encoding="utf-8")
        else:
            ref_name = next(iter(refs))
            ref_path = inputs / ref_name
            (job / "log_reference.txt").write_text(f"Cached shape reference from {ref_path}\n", encoding="utf-8")
            if ref_name.endswith("_trellis.glb"):
                timings = {"reference": 1, "b0dump": 1, "bake": 2}
                (job / "log_b0dump.txt").write_text("[sil] dumped\n", encoding="utf-8")
            else:
                timings = {"reference": 1, "bake": 2}
        bake.atomic_json(job / "timings.json", timings)
        (job / "contact.png").write_bytes(b"proof")
        (job / "log_export_check.txt").write_text("PASS")
        return list(job.iterdir()), refs

    def fixture(self):
        self.ref = self.inputs / (NAME + "_b0.npz")
        self.ref.write_bytes(b"reference")
        files, refs = self.fake_build(NAME, CODE, self.inputs, self.src)
        done = bake.save_result(self.out, NAME, CODE, PIN, "A100", files, refs)
        bake.write_run(self.out, PIN, TARGETS, {NAME: done}, {NAME: refs})
        return self.out / NAME

    @contextlib.contextmanager
    def simulated_run(self, *selection, pin=PIN):
        args = ["runner", "--pin", pin, "--out-dir", str(self.out), "--inputs", str(self.inputs), *selection]
        with patch.object(bake, "DRIVE", self.root), patch.object(bake, "SCRATCH", self.root), \
                patch.object(sys, "argv", args), patch.object(bake, "git", side_effect=[pin, ""]), \
                patch.object(bake, "hardware", return_value="A100") as probe, \
                patch.object(bake, "build", side_effect=self.fake_build) as build:
            yield probe, build

    def test_review_without_approval_and_legacy_resume(self):
        path = self.out / "run_manifest.json"
        with self.simulated_run("--ships", NAME) as (_, build):
            bake.main()
            build.assert_called_once()
        run = bake.read(path)
        self.assertEqual(run.pop("purpose"), "review")
        for legacy in (False, True):
            if legacy:
                bake.atomic_json(path, run)
                bake.verify(self.out, purpose="review")
            before = path.read_bytes()
            with self.simulated_run("--ships", NAME, "--purpose", "final") as (probe, build):
                with self.assertRaisesRegex(ValueError, "purpose changed"):
                    bake.main()
                probe.assert_not_called()
                build.assert_not_called()
            self.assertEqual(path.read_bytes(), before)
        with self.simulated_run("--ships", NAME, "--purpose", "review") as (_, build):
            bake.main()
            build.assert_not_called()
        self.assertEqual(bake.read(path)["purpose"], "review")

    def test_final_purpose_survives_interruption(self):
        path = self.out / "run_manifest.json"
        args = ("--ships", NAME, "--purpose", "final")
        with self.simulated_run(*args) as (probe, _):
            probe.side_effect = InterruptedError
            with self.assertRaises(InterruptedError):
                bake.main()
        self.assertEqual(bake.read(path)["purpose"], "final")
        with self.simulated_run("--ships", NAME) as (probe, _):
            with self.assertRaisesRegex(ValueError, "purpose changed"):
                bake.main()
            probe.assert_not_called()
        with self.simulated_run(*args):
            bake.main()
        self.assertEqual(bake.read(path)["purpose"], "final")
        bake.verify(self.out)
        with self.assertRaisesRegex(ValueError, "Wrong run purpose"):
            bake.verify(self.out, purpose="review")
        self.assertNotEqual(self.cli("--dry-run", "--purpose", "other").returncode, 0)

    def test_resolution_test_changes_only_bake_size(self):
        name = "hegemony_H10"
        recipe = bake.read(bake.RC / "ships" / (name + ".json"))
        steps = list(bake.ship_steps(name, self.src, None))
        command = next(step.argv for step in steps if step.label == "bake")
        self.assertEqual(command[-2:], [str(recipe.get("bake_res", 4096)), "64"])
        command[-2] = "8192"
        with patch.object(bake, "run_steps", side_effect=InterruptedError) as run:
            with self.assertRaises(InterruptedError):
                bake.build(name, recipe["game_code"], self.inputs, self.src, bake.sheet_fingerprint(name),
                           bake_res=8192)
        self.assertEqual(list(run.call_args.args[0]), steps)

    def test_resolution_test_preflight(self):
        for args, error in ((("--ships", NAME, "--strict"), "--strict"), ((), "--ships")):
            result = self.cli("--dry-run", "--bake-res", "8192", *args)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)
        for size in ("512", "3072", "32768"):
            result = self.cli("--dry-run", "--ships", NAME, "--bake-res", size)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("--bake-res", result.stderr)
        for size in ("1024", "8192", "16384"):
            result = self.cli("--dry-run", "--ships", "hegemony_H10", "--bake-res", size,
                              "--inputs", str(self.inputs))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("bake_res_override " + size, result.stdout)
        self.assertFalse(self.out.exists())

    def test_resolution_test_manifest_resume_and_verify(self):
        name = "hegemony_H10"
        selection = ("--ships", name)
        override = ("--bake-res", "8192")
        path = self.out / "run_manifest.json"
        with self.simulated_run(*selection, *override) as (probe, _):
            probe.side_effect = InterruptedError("disconnect before first ship")
            with self.assertRaises(InterruptedError):
                bake.main()
        self.assertEqual(bake.read(path)["bake_res_override"], 8192)
        with self.simulated_run(*selection, *override) as (_, build):
            bake.main()
            self.assertEqual(build.call_args.args[-1], 8192)
        self.assertEqual(bake.read(path)["bake_res_override"], 8192)
        for flags in ((), ("--partial",), (*selection, *override)):
            result = self.cli("--verify", *flags)
            self.assertEqual(result.returncode, 0, result.stderr)
            notice = "resolution test (bake_res_override 8192): pictures only, never publish"
            self.assertEqual(result.stdout.splitlines().count(notice), 1)
            self.assertIn("PASS " + name, result.stdout)
        with self.simulated_run(*selection, *override) as (probe, build):
            bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        before = path.read_bytes()
        for flags in ((), ("--bake-res", "4096")):
            with self.simulated_run(*selection, *flags) as (probe, build):
                with self.assertRaisesRegex(ValueError, "use a new run name"):
                    bake.main()
                probe.assert_not_called()
                build.assert_not_called()
                self.assertEqual(path.read_bytes(), before)
        (self.out / name / "contact.png").write_bytes(b"changed")
        self.assertNotEqual(self.cli("--verify").returncode, 0)

    def test_recipe_run_cannot_resume_as_resolution_test(self):
        self.fixture()
        self.assertNotIn("bake_res_override", bake.read(self.out / "run_manifest.json"))
        with self.simulated_run("--ships", NAME, "--bake-res", "4096"):
            with self.assertRaisesRegex(ValueError, "use a new run name"):
                bake.main()

    def test_strict_preflight_stops_before_output_or_gpu(self):
        (self.inputs / (NAME + "_b0.npz")).write_bytes(b"ready")
        missing = "voidsworn_SF3"
        (self.inputs / (missing + "_b0.npz")).touch()  # corrupt cache
        for mode in (("--dry-run",), ()):
            with self.subTest(mode=mode), self.simulated_run(
                    "--strict", "--ships", NAME + "," + missing, *mode) as (probe, build):
                with self.assertRaisesRegex(ValueError, "Blocked targets: " + missing):
                    bake.main()
                probe.assert_not_called()
                build.assert_not_called()
                self.assertFalse(self.out.exists())
        with self.simulated_run("--strict", "--ships", NAME) as (probe, build):
            bake.main()
            probe.assert_called_once()
            build.assert_called_once()

    def test_strict_verify_offline_selection_and_pin(self):
        self.fixture()
        self.assertNotEqual(self.cli("--verify", "--faction", "all").returncode, 0)
        args = ("--verify", "--strict")
        for flags, error in (
                ((), "full --pin"),
                (("--pin", PIN), "Wrong target list"),
                (("--pin", PIN, "--faction", "voidsworn"), "Wrong target list"),
                (("--pin", "b" * 40, "--ships", CODE), "Wrong git pin")):
            result = self.cli(*args, *flags)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)
        result = self.cli(*args, "--pin", PIN, "--faction", "voidsworn", "--ships", CODE)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sheet_commands_and_external_preference(self):
        for name in ("voidsworn_SF3", "voidsworn_SB4"):
            recipe = bake.read(bake.RC / "ships" / (name + ".json"))
            self.assertIsNone(bake.reference(self.inputs, name))
            steps = list(bake.ship_steps(name, self.root, None))
            b0 = self.root / "b0.npz"
            self.assertEqual(steps[1], bake.Step(3, "b0dump", bake.blender(
                bake.R / "sil_dump.py", b0, "build", "sheet_hull", recipe["cell"]), "[sil] dumped"))
            self.assertFalse(any(step.stage == 2 for step in steps))
            npz = self.inputs / (name + "_b0.npz")
            npz.write_bytes(b"cached")
            self.assertEqual(bake.reference(self.inputs, name), npz)
            cached = list(bake.ship_steps(name, self.root, npz))
            self.assertEqual(steps[2:], cached[2:])
            self.assertIn(str(b0), next(step.argv for step in steps if step.label == "bake"))
            glb = self.inputs / (name + "_trellis.glb")
            fixture_glb(glb)
            self.assertEqual(bake.fingerprint(name, self.inputs), (glb.name, {glb.name: bake.digest(glb)}))

    def test_sheet_requires_recipe_and_source(self):
        name = "voidsworn_SF3"
        recipes = self.root / "ships"
        recipes.mkdir()
        recipe = recipes / (name + ".json")
        with patch.object(bake, "RC", self.root):
            bake.atomic_json(recipe, dict(hull="other", sheet=name))
            with self.assertRaisesRegex(ValueError, "No build sheet"):
                bake.reference(self.inputs, name)
            bake.atomic_json(recipe, dict(hull="sheet_hull", sheet="absent"))
            with self.assertRaisesRegex(ValueError, "Missing build sheet"):
                bake.reference(self.inputs, name)

    def test_sheet_offline_and_resume(self):
        name = "voidsworn_SF3"
        with self.simulated_run("--strict", "--ships", name):
            bake.main()
        args = ("--verify", "--strict", "--pin", PIN, "--ships", name)
        result = self.cli(*args)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = self.out / "run_manifest.json"
        run = bake.read(manifest)
        refs = run["inputs"][name]
        self.assertEqual(refs["reference_mode"], "sheet_hull")
        self.assertEqual(set(refs), {"reference_mode", name + ".json", name + ".py", name + "_inv.py"})
        sheets = self.root / "build_sheets/ships"
        sheets.mkdir(parents=True)
        for source in bake.sheet_sources(name):
            if source.suffix == ".py":
                (sheets / source.name).write_bytes(source.read_bytes())
        with patch.object(bake, "BL", self.root):
            bake.verify(self.out, PIN, run["targets"])
            (sheets / (name + "_inv.py")).write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Changed inputs"):
                bake.verify(self.out, PIN, run["targets"])
        marker = self.out / name / ".done.json"
        row = bake.read(marker)
        row["inputs"][name + ".py"] = "0" * 64
        bake.atomic_json(marker, row)
        self.assertNotEqual(self.cli(*args).returncode, 0)
        # Even matching forged receipts must disagree with the actual checkout.
        run["completed"][name] = row
        run["inputs"][name] = row["inputs"]
        bake.atomic_json(manifest, run)
        self.assertIn("Changed inputs", self.cli(*args).stderr)
        with self.assertRaisesRegex(ValueError, "Changed inputs"):
            bake.plan(self.out, PIN, run["targets"], self.inputs)
        # Forged cached-reference substitutions must fail offline strict verify too.
        for forged_name, pattern in (
                (name + "_b0.npz", "Missing cached reference evidence"),
                ("other_trellis.glb", "Invalid cached reference")):
            forged = {forged_name: "0" * 64}
            row["inputs"] = forged
            bake.atomic_json(marker, row)
            run["completed"][name] = row
            run["inputs"][name] = forged
            bake.atomic_json(manifest, run)
            bad = self.cli(*args)
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn(pattern, bad.stderr)

    def test_strict_verify_full_fleet(self):
        targets = bake.discover()
        for name in targets:
            (self.inputs / (name + "_b0.npz")).write_bytes(b"reference")
        with self.simulated_run("--strict"):
            bake.main()
        result = self.cli("--verify", "--strict", "--pin", PIN)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"PASS {len(targets)} verified", result.stdout)

    def test_partial_verify_keeps_saved_ships_of_failed_batch(self):
        # A strict batch stops at its first failed ship; the ships saved before it stay usable.
        for name in bake.discover():
            (self.inputs / (name + "_b0.npz")).write_bytes(b"reference")
        order = list(bake.discover())
        failed = order[5]

        def build(name, *args):
            if name == failed:
                raise ValueError("FAIL detail floor")
            return self.fake_build(name, *args)

        with self.simulated_run("--strict") as (_, mock):
            mock.side_effect = build
            with self.assertRaisesRegex(ValueError, "detail floor"):
                bake.main()
        run = bake.read(self.out / "run_manifest.json")
        self.assertEqual(run["status"], "incomplete")
        self.assertEqual(list(run["completed"]), order[:5])
        self.assertNotEqual(self.cli("--verify").returncode, 0)
        self.assertNotEqual(self.cli("--partial").returncode, 0)
        result = self.cli("--verify", "--partial")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"PARTIAL 5 of {len(order)} verified at {PIN}", result.stdout)
        self.assertIn("NOT BAKED " + ", ".join(order[5:]), result.stdout)
        self.assertEqual(sum(line.startswith("PASS ") for line in result.stdout.splitlines()), 5)
        result = self.cli("--verify", "--partial", "--strict", "--pin", PIN)
        self.assertEqual(result.returncode, 0, result.stderr)
        # Every saved ship is still checked in full.
        saved = self.out / order[0]
        good = next(saved.glob("*_base.png"))
        data = good.read_bytes()
        good.write_bytes(b"bad data")
        self.assertNotEqual(self.cli("--verify", "--partial").returncode, 0)
        good.write_bytes(data)
        self.assertEqual(self.cli("--verify", "--partial").returncode, 0)
        # A folder for a ship the manifest never saved is refused.
        (self.out / failed).mkdir()
        result = self.cli("--verify", "--partial")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unexpected or missing run files", result.stderr)
        (self.out / failed).rmdir()
        # A disconnect between the ship's save and the run manifest update leaves a receipt with no row.
        run = bake.read(self.out / "run_manifest.json")
        lost = order[4]
        done = {k: v for k, v in run["completed"].items() if k != lost}
        bake.write_run(self.out, PIN, run["targets"], done, run["inputs"])
        self.assertNotEqual(self.cli("--verify").returncode, 0)
        result = self.cli("--verify", "--partial")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"PARTIAL 5 of {len(order)}", result.stdout)
        self.assertIn(f"PASS {lost} ", result.stdout)
        self.assertIn("receipt only", result.stdout)
        self.assertIn("NOT BAKED " + ", ".join(order[5:]), result.stdout)
        # That receipt must still match its pinned inputs and its files.
        marker = self.out / lost / ".done.json"
        original = marker.read_text()
        receipt = json.loads(original)
        ref = next(iter(receipt["inputs"]))
        receipt["inputs"][ref] = "f" * 64
        marker.write_text(json.dumps(receipt))
        result = self.cli("--verify", "--partial")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Changed inputs", result.stderr)
        marker.write_text(original)
        lost_map = next((self.out / lost).glob("*_base.png"))
        lost_data = lost_map.read_bytes()
        lost_map.write_bytes(b"bad data")
        self.assertNotEqual(self.cli("--verify", "--partial").returncode, 0)
        lost_map.write_bytes(lost_data)
        self.assertEqual(self.cli("--verify", "--partial").returncode, 0)
        # A same-pin resume records the lost row and finishes the batch.
        bake.write_run(self.out, PIN, run["targets"], run["completed"], run["inputs"])
        (self.out / "not_a_target").mkdir()
        result = self.cli("--verify", "--partial")
        self.assertIn("Unexpected or missing run files", result.stderr)
        (self.out / "not_a_target").rmdir()
        # A finished batch reads as a normal PASS under --partial.
        with self.simulated_run("--strict"):
            bake.main()
        result = self.cli("--verify", "--partial")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"PASS {len(order)} verified", result.stdout)
        self.assertNotIn("PARTIAL", result.stdout)

    def test_partial_fleet_then_resume(self):
        targets = bake.discover()
        missing = {"voidsworn_SF3", "voidsworn_SB4"}
        for name in missing:
            (self.inputs / (name + "_b0.npz")).touch()
        ready = targets.keys() - missing
        self.assertEqual(len(ready), len(targets) - len(missing))
        for name in ready:
            (self.inputs / (name + "_b0.npz")).write_bytes(b"reference")
        with self.simulated_run("--faction", "all") as (_, build):
            with self.assertRaisesRegex(ValueError, f"Incomplete bake: {len(ready)}/{len(targets)}"):
                bake.main()
            self.assertCountEqual([call.args[0] for call in build.call_args_list], ready)
        manifest = bake.read(self.out / "run_manifest.json")
        self.assertEqual(manifest["status"], "incomplete")
        self.assertEqual(manifest["completed"].keys(), ready)
        self.assertEqual(manifest["blocked"].keys(), missing)
        self.assertEqual(manifest["inputs"].keys(), ready)
        for name in missing:
            self.assertIn(name + "_b0.npz", manifest["blocked"][name])
        self.assertNotEqual(self.cli("--verify").returncode, 0)
        with self.simulated_run() as (probe, build):
            with self.assertRaisesRegex(ValueError, "Incomplete bake"):
                bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        for name in missing:
            (self.inputs / (name + "_b0.npz")).write_bytes(b"restored")
        with self.simulated_run() as (_, build):
            bake.main()
            self.assertCountEqual([call.args[0] for call in build.call_args_list], missing)
        self.assertEqual(bake.read(self.out / "run_manifest.json")["blocked"], {})
        bake.verify(self.out, PIN, targets)

    def test_changed_reference_stops_resume(self):
        self.fixture()
        self.ref.write_bytes(b"different")
        with self.simulated_run("--ships", NAME) as (probe, build):
            with self.assertRaisesRegex(ValueError, "Changed inputs for " + NAME):
                bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        result = self.cli("--verify", "--inputs", str(self.inputs))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Changed inputs for " + NAME, result.stderr)

    def test_interrupted_batch_pins_unfinished_reference(self):
        second = "voidsworn_S9O"
        selection = ("--ships", NAME + "," + second)
        pin = bake.git("rev-parse", "HEAD")
        refs = {name: self.inputs / (name + "_b0.npz") for name in (NAME, second)}
        for ref in refs.values():
            ref.write_bytes(b"original")

        def interrupt(name, *args):
            if name == second:
                raise InterruptedError("disconnect")
            return self.fake_build(name, *args)

        with self.simulated_run(*selection, pin=pin) as (_, build):
            build.side_effect = interrupt
            with self.assertRaises(InterruptedError):
                bake.main()
        run = bake.read(self.out / "run_manifest.json")
        self.assertEqual(list(run["completed"]), [NAME])
        self.assertEqual(run["inputs"], {n: {p.name: bake.digest(p)} for n, p in refs.items()})

        def snapshot():
            return {p: (p.stat().st_mtime_ns, p.read_bytes()) for p in self.out.rglob("*") if p.is_file()}

        before = snapshot()
        refs[second].write_bytes(b"replacement")
        with self.simulated_run(*selection, pin=pin) as (probe, build):
            with self.assertRaisesRegex(ValueError, "Changed inputs for " + second):
                bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        for mode in ((), ("--verify",)):
            result = self.cli(*mode, *selection, "--pin", pin, "--inputs", str(self.inputs))
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Changed inputs for " + second, result.stderr)
        self.assertEqual(snapshot(), before)

    def test_sheet_reference_ignores_stale_cache(self):
        # Issue 3910: HB1 is its own shape now; the old HF1D-wedge reference must never reach either craft.
        fighter, bomber = "hegemony_HF1D", "hegemony_HB1"
        self.assertTrue(bake.sheet_reference_only(bomber))
        self.assertFalse(bake.sheet_reference_only(fighter))
        stale = self.inputs / (bomber + "_b0.npz")
        stale.write_bytes(b"old HF1D-wedge bomber")
        self.assertIsNone(bake.reference(self.inputs, bomber))
        self.assertIsNone(bake.reference(self.inputs, fighter))
        self.assertEqual(bake.cached_reference_names(fighter), {fighter + "_trellis.glb", fighter + "_b0.npz"})
        selection = ("--ships", fighter + "," + bomber)
        with self.simulated_run(*selection):
            bake.main()
        pins = bake.read(self.out / "run_manifest.json")["inputs"]
        self.assertEqual(pins, {name: bake.sheet_fingerprint(name) for name in (fighter, bomber)})
        # the fighter's own cache still wins for the fighter, and changes its pin
        (self.inputs / (fighter + "_b0.npz")).write_bytes(b"fighter")
        with self.simulated_run(*selection) as (probe, build):
            with self.assertRaisesRegex(ValueError, "Changed inputs for " + fighter):
                bake.main()
            probe.assert_not_called()
            build.assert_not_called()

    def test_conflicting_receipt_preserves_manifest(self):
        folder = self.fixture()
        path = self.out / "run_manifest.json"
        before = path.read_bytes()
        row = bake.read(folder / ".done.json")
        row["gpu"] = "T4"
        bake.atomic_json(folder / ".done.json", row)
        with self.simulated_run("--ships", NAME) as (probe, build):
            with self.assertRaisesRegex(ValueError, "Run and checkpoint disagree"):
                bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        self.assertEqual(path.read_bytes(), before)
        self.assertNotEqual(self.cli("--verify").returncode, 0)

    def test_staged_rebuild_removes_obsolete_map(self):
        folder = self.fixture()
        obsolete = folder / "old_map.png"
        obsolete.write_bytes(b"obsolete")
        before = {p.name: p.read_bytes() for p in folder.iterdir()}
        (self.src / (CODE + "_base.png")).write_bytes(b"broken")
        with self.assertRaisesRegex(ValueError, "Bad export size"):
            bake.save_result(self.out, NAME, CODE, PIN, "A100", list(self.src.iterdir()),
                             {self.ref.name: bake.digest(self.ref)})
        self.assertEqual({p.name: p.read_bytes() for p in folder.iterdir()}, before)
        with self.simulated_run("--ships", NAME) as (_, build):
            bake.main()
            build.assert_called_once()
        self.assertFalse(obsolete.exists())
        self.assertEqual(set(self.out.iterdir()), {folder, self.out / "run_manifest.json"})
        bake.verify(self.out)

    def test_failed_publish_restores_previous_folder(self):
        folder = self.fixture()
        stage = self.out / "replacement.tmp"
        stage.mkdir()
        with patch.object(sys, "platform", "win32"), patch.object(bake.os, "replace", side_effect=OSError):
            self.assertRaises(OSError, bake.publish, stage, folder)
        self.assertTrue(stage.is_dir())
        bake.verify(self.out)

    def test_contact_labels_above_provenance(self):
        from PIL import Image, ImageChops
        with patch.object(sys, "path", [str(bake.ROOT / "tools"), *sys.path]):
            import picture_provenance as provenance
            cell = bake.read(bake.RC / "ships" / (NAME + ".json"))["cell"]
            blank = Image.new("RGB", (480, 320), "#10131a")
            for view in ("hero", "hero_s", "battle", "top", "below", "side_s"):
                provenance.save_picture(blank, self.root / "r" / f"{cell}_{view}.png", "paint proof")
            bake.contact_sheet(self.root, NAME, CODE)
        path = self.root / "contact.png"
        self.assertEqual(provenance.verify(path)["stamp_box"][1], 622)
        # Restore the pixels under the real strip so an obscured label also fails.
        with provenance.open_picture(path) as sheet:
            self.assertEqual(sheet.size, (1440, 720))
            ink = ImageChops.difference(sheet, Image.new("RGB", sheet.size, "#10131a"))
            for x in (0, 480, 960):
                label = ink.crop((x, 311, x + 480, 720)).getbbox()
                self.assertIsNotNone(label)
                self.assertLessEqual(311 + label[3], 720 - 98)

    def test_resume_verify_and_corruption(self):
        folder = self.fixture()
        before = {p: p.stat().st_mtime_ns for p in self.out.rglob("*")}
        result = self.cli("--verify")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(before, {p: p.stat().st_mtime_ns for p in self.out.rglob("*")})
        done, blocked, _ = bake.plan(self.out, PIN, TARGETS, self.inputs)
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
        with self.assertRaisesRegex(ValueError, "Run and checkpoint disagree"):
            bake.plan(self.out, PIN, TARGETS, self.inputs)
        bake.write_run(self.out, PIN, TARGETS, {}, record["inputs"])
        self.assertRaises(ValueError, bake.verify, self.out)
        # Simulate a disconnect between .done.json and the run manifest.
        self.ref.write_bytes(b"different")
        with self.assertRaisesRegex(ValueError, "Changed inputs"):
            bake.plan(self.out, PIN, TARGETS, self.inputs)
        self.ref.write_bytes(b"reference")
        with self.simulated_run("--ships", NAME) as (probe, build):
            bake.main()
            probe.assert_not_called()
            build.assert_not_called()
        bake.verify(self.out)
        (folder / "manifest_entry.json").unlink()
        self.assertFalse(bake.plan(self.out, PIN, TARGETS, self.inputs)[0])

    def test_fully_resumed_run_never_probes_gpu(self):
        self.fixture()
        with self.simulated_run("--ships", NAME) as (probe, build):
            bake.main()
            probe.assert_not_called()
            build.assert_not_called()

    def test_strict_prepare_reports_missing_and_retries(self):
        vt = self.root / "Downloads/voidsworn_test"
        refs = vt / "bakeoff"
        refs.mkdir(parents=True)
        dest = self.root / "Downloads/voidsworn_inputs"

        def prepare():
            return subprocess.run([sys.executable, "-B", str(HERE / "colab_bake_runner.py"),
                                   "--strict", "--prepare-inputs"], capture_output=True, text=True,
                                  env=dict(os.environ, HOME=str(self.root), USERPROFILE=str(self.root)))

        missing = {"voidsworn_SF3", "voidsworn_SB4"}
        for name in bake.discover().keys() - missing:
            fixture_glb(refs / (name + "_trellis.glb"))
        result = prepare()
        self.assertNotEqual(result.returncode, 0)
        for name in missing | {bake.CRUISER}:
            self.assertIn(name, result.stdout)
        self.assertNotIn("Upload this folder", result.stdout)
        self.assertFalse(dest.exists())
        cruiser = vt / "build/godot/assets/ships" / bake.CRUISER
        cruiser.mkdir(parents=True)
        fixture_glb(cruiser / (bake.CRUISER + ".glb"), ["base.jpg", "detail.jpg"])
        result = prepare()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(dest.exists())
        for item in ("base.jpg", "detail.jpg"):
            self.assertIn(item, result.stdout)
            (cruiser / item).write_bytes(b"map")
        result = prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        # Sheet-only recipes stage no reference and dump their own sheet (issue 3910).
        targets = bake.discover()
        sheet_only = {name for name in targets if bake.sheet_reference_only(name)}
        self.assertEqual(sheet_only, {"hegemony_HB1", "hegemony_H9E_gunship", "voidsworn_S10_gunship", "voidsworn_S10_lance"})
        self.assertEqual(len(list(dest.glob("*_trellis.glb"))), len(targets) - len(missing) - len(sheet_only))
        for name in missing | sheet_only:
            self.assertIn(f"INFO {name}: using build sheet hull", result.stdout)
            self.assertIsNone(bake.reference(dest, name))
        self.assertTrue((dest / bake.CRUISER / "detail.jpg").is_file())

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
        # issue 3910: the PC's old HB1 reference is not staged; HB1 and HF1D both dump their own sheets
        self.assertFalse((dest / "hegemony_HB1_b0.npz").exists())
        self.assertIsNone(bake.reference(dest, "hegemony_HB1"))
        self.assertIsNone(bake.reference(dest, "hegemony_HF1D"))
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
            self.assertIn(b"-I -B" if b"python" in raw.lower() else b"gcloud", raw)  # GCP_SETUP.bat runs no Python
        verifier = (HERE / "SYNC_FROM_DRIVE_CHECK.bat").read_text()
        self.assertIn("--verify %*", verifier)
        self.assertIn("--prepare-inputs --strict", (HERE / "PREPARE_DRIVE_INPUTS.bat").read_text())
        self.assertNotIn("build", verifier.lower())

    def test_notebook_cell3_403_and_cell6_partial(self):
        from types import SimpleNamespace as NS
        nb, orig = bake.read(HERE / "voidsworn_a100_bulk_bake.ipynb"), self.root / "origin_repo"; orig.mkdir()
        git = lambda *a: subprocess.check_output(["git", "-C", str(orig), *a], text=True).strip()
        for c in (("init", "-q", "-b", "main"), ("config", "user.email", "t@t"), ("config", "user.name", "t"), ("config", "uploadpack.allowFilter", "true"), ("config", "uploadpack.allowReachableSHA1InWant", "true")): git(*c)
        (orig / "a").write_text("1"); git("add", "."); git("commit", "-q", "-m", "c1"); on_main = git("rev-parse", "HEAD")
        git("checkout", "-q", "-b", "side"); (orig / "b").write_text("2"); git("add", "."); git("commit", "-q", "-m", "s"); off_main = git("rev-parse", "HEAD")
        git("checkout", "-q", "main"); (orig / "c").write_text("3"); git("add", "."); git("commit", "-q", "-m", "c2")
        fn = next(n for n in ast.parse("".join(nb["cells"][2]["source"]).replace("https://github.com/rcbailey12/voidsworn.git", orig.as_uri())).body if getattr(n, "name", "") == "checkout")
        err_cls = type("FakeHTTPError", (Exception,), {"__init__": lambda s, c: setattr(s, "response", NS(status_code=c))})
        def run_checkout(pin, code, merge_base=on_main, fail_fetch=False):
            sub = NS(check_output=subprocess.check_output, DEVNULL=subprocess.DEVNULL, run=lambda argv, **k: subprocess.CompletedProcess(argv, 128) if fail_fetch and "fetch" in argv else subprocess.run(argv, **k))
            ns = dict(os=os, re=re, base64=None, subprocess=sub, github_token=lambda: "", Path=lambda p: self.root if p == "/content" else Path(p), run=lambda *a, **k: subprocess.run(list(map(str, a)), check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **k))
            exec(compile(ast.Module([fn], []), "cell3", "exec"), ns)
            resp = NS(raise_for_status=(lambda: (_ for _ in ()).throw(err_cls(code))) if code >= 400 else (lambda: None), json=lambda: {"merge_base_commit": {"sha": merge_base}})
            with patch.dict(sys.modules, {"requests": NS(get=lambda *a, **k: resp, HTTPError=err_cls)}): return ns["checkout"](pin)
        self.assertEqual(run_checkout(on_main, 403)[1], on_main); self.assertIn("GITHUB_TOKEN", self.output.getvalue())
        self.assertRaisesRegex(ValueError, "not on main", run_checkout, off_main, 403); self.assertFalse((self.root / ("voidsworn-" + off_main)).exists())
        self.assertRaisesRegex(RuntimeError, "GITHUB_TOKEN", run_checkout, on_main, 403, fail_fetch=True)
        self.assertRaises(err_cls, run_checkout, on_main, 404); self.assertRaisesRegex(ValueError, "not on main", run_checkout, on_main, 200, off_main)
        (self.root / "run_manifest.json").write_text("{}", encoding="utf-8")
        for partial in (False, True):
            seen = []; exec(compile("".join(nb["cells"][5]["source"]).replace("PARTIAL = False", f"PARTIAL = {partial}"), "cell6", "exec"), dict(os=os, OUT=self.root, MY_DRIVE=self.root, cmd=["runner"], run=lambda *a: seen.append(list(a))))
            self.assertEqual("--partial" in seen[0], partial)

    def test_publish_drivefs_errno_fallback(self):
        import errno
        libc = type("LibC", (), {"renameat2": staticmethod(lambda *a: -1)})()
        for err, ok in ((errno.EXDEV, True), (errno.EPERM, True), (errno.EACCES, False)):
            folder, stage = self.root / f"t_{err}", self.root / f"s_{err}"; folder.mkdir(); stage.mkdir()
            (folder / "old.txt").write_text("old", encoding="utf-8"); (stage / "new.txt").write_text("new", encoding="utf-8")
            with patch.object(sys, "platform", "linux"), patch("ctypes.CDLL", return_value=libc), patch("ctypes.get_errno", return_value=err):
                if ok: bake.publish(stage, folder); self.assertEqual([p.name for p in folder.iterdir()], ["new.txt"])
                else:
                    with self.assertRaises(OSError) as ctx: bake.publish(stage, folder)
                    self.assertEqual(ctx.exception.errno, err)

    def test_cuda_fallback_warning(self):
        warn = "WARNING: Cycles fell back to CUDA (expected OPTIX)"
        def run_hw(rc, text):
            with patch.object(sys, "platform", "linux"), patch.object(Path, "is_dir", return_value=True), patch.object(subprocess, "check_output", side_effect=["Blender 4.5.14 LTS\n", "A100\n"]), patch.object(subprocess, "run", return_value=subprocess.CompletedProcess(["blender"], rc, stdout=text)):
                return bake.hardware()
        for text, expect in (("Cycles device: OPTIX (A100)\n", False), ("Cycles device: CUDA (L4)\n", True)):
            self.output.seek(0); self.output.truncate(0); seen_env = {}
            with patch.object(subprocess, "run", side_effect=lambda *a, stdout, env, **k: (seen_env.update(env), stdout.write(text.encode()), subprocess.CompletedProcess([], 0))[2]):
                bake.run_steps([bake.Step(5, "bake", ["stub"], gpu=True)], self.root, NAME)
            self.assertEqual((warn in self.output.getvalue(), seen_env.get("VOIDSWORN_CLEAN_NORMAL_TMP")), (expect, "1"))
            self.output.seek(0); self.output.truncate(0); self.assertEqual((run_hw(0, text), warn in self.output.getvalue()), ("A100", expect))
        self.assertRaises(subprocess.CalledProcessError, run_hw, 1, "Cycles device: CPU\n")

    def test_paint_stack_normal_height_cleanup(self):
        import shutil
        Box = type("Box", (), {"__init__": lambda s, **kw: s.__dict__.update(kw)})
        fn = next(n for n in ast.parse((bake.BL / "kits/shared/paint_stack.py").read_text(encoding="utf-8")).body if getattr(n, "name", "") == "bake")
        for clean_env, boom, gone in ((None, False, False), (None, True, True), ("1", False, True), ("1", True, True)):
            created, mk = [], lambda k: Box(type=k, label="", inputs={"Normal": Box(links=[]), "Color": Box(links=[]), "Vector": Box(links=[])}, outputs={0: "o", "Color": "c"})
            chain = [Box(type="MATH", label="", inputs=[]) for _ in range(805)]
            for a, b in zip(chain, chain[1:]): a.inputs = [Box(links=[Box(from_node=b)])]
            nodes = type("Nodes", (list,), {"active": Box(image=Box(size=(4, 4))), "new": lambda s, k: mk(k), "remove": lambda s, n: None})([Box(type="BSDF_PRINCIPLED", label="", inputs={"Normal": Box(links=[Box(from_socket=Box(node=chain[0]))])}), Box(type="OUTPUT_MATERIAL", label="", inputs={"Surface": Box(links=[])}), Box(type="MATH", label="NORMAL_PATCHWORK_HEIGHT", outputs=[Box(links=[Box(to_socket="dst")])])])
            mat = Box(name="hull", node_tree=Box(nodes=nodes, links=Box(new=lambda a, b: None, remove=lambda l: None)), get=lambda k, d=False: True)
            save, load = (lambda p, scene=None: Path(p).write_bytes(b"\0" * 24 + b"\x10")), (lambda p, check_existing=False: (created.append(Path(p).parent), Box(colorspace_settings=Box(name="")))[1])
            fake_bpy = Box(context=Box(scene=Box(render=Box(bake=Box(use_clear=False))), view_layer=Box(objects=Box(active=None))), ops=Box(object=Box(select_all=lambda **k: None, bake=lambda type=None, **k: (_ for _ in ()).throw(RuntimeError("normal fail")) if boom and type == "NORMAL" else None)),
                           data=Box(images=Box(new=lambda *a, **k: Box(colorspace_settings=Box(name=""), save_render=save), load=load, remove=lambda i: None), scenes=Box(new=lambda n: Box(view_settings=Box(), render=Box(image_settings=Box())), remove=lambda s: None)))
            ns = dict(bpy=fake_bpy, time=bake.time, INFO={}, np=None)  # normal_bake_diagnostic.py minimal globals
            exec(compile(ast.Module([fn], []), "paint_stack.py", "exec"), ns)
            obj, env = Box(select_set=lambda v: None, material_slots=[Box(material=mat)]), {k: v for k, v in os.environ.items() if k != "VOIDSWORN_CLEAN_NORMAL_TMP"}
            if clean_env is not None: env["VOIDSWORN_CLEAN_NORMAL_TMP"] = clean_env
            with patch.dict(os.environ, env, clear=True):
                if boom: self.assertRaisesRegex(RuntimeError, "normal fail", ns["bake"], obj, "NORMAL", 4)
                else: ns["bake"](obj, "NORMAL", 4)
            self.addCleanup(shutil.rmtree, created[0], True); row = ns["INFO"]["normal_height_maps"][0]
            self.assertTrue(len(created) == 1 and created[0].name.startswith("voidsworn_normal_height_") and (not created[0].exists()) == gone and ("path" in row and Path(row["path"]).is_file()) == (not gone))


if __name__ == "__main__":
    result = unittest.main(verbosity=2, exit=False).result
    if not result.wasSuccessful():
        sys.exit(1)
    print(f"PASS {result.testsRun} CPU-only checks, {len(bake.discover())} active recipes plus the station pair")
