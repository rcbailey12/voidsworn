"""Local Colab publisher tests with real verifier, installer, backups and undo. No Godot needed."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import call, patch

PC = Path(__file__).resolve().parent
sys.path[:0] = [str(PC), str(PC.parent / "colab")]
import publish_colab as colab
import stale_bakes
from publish_colab import publish
from colab_bake_selftest import bake, fixture_glb
import manifest_merge as merge


PIN = "a" * 40
APPROVAL = "https://github.com/rcbailey12/voidsworn/issues/3245#issuecomment-12345"
TARGETS = {"deathless_E12": "D21_23", "deathless_E12_turreted": "d_harvester_t"}


def comment(body=f"Ryan R547 OK {PIN} deathless", user="rcbailey12", url=APPROVAL):
    return json.dumps(dict(html_url=url, user=dict(login=user), body=body))


class PublishTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.work, self.game, self.run = root / "work", root / "godot", root / "run"
        self.work.mkdir()
        (self.work / "undo_template.bat").write_bytes(b"undo __COLAB_CODE__\r\nexit /b 1\r\n")
        # Load the same here-string publish_ship.bat gets by dot-sourcing the bench.
        script = (PC / "jobs/colab_review_bench.ps1").read_text(encoding="utf-8")
        helper = self.work / "review.py"
        helper.write_text(script.split("$reviewPython = @'\n", 1)[1].split("\n'@", 1)[0], encoding="utf-8")
        self.review = colab.load_module("review", helper)
        self.recipes = PC.parent / "recipe/ships"
        self.calls = []
        self.refreshed = set()
        targets = dict(TARGETS, voidsworn_S10="V16_37")
        inputs = {name: {name + "_b0.npz": "a" * 64} for name in targets}
        saved = {}
        for name, code in TARGETS.items():
            folder = self.run / name
            folder.mkdir(parents=True)
            glb, tex = folder / (code + ".glb"), folder / (code + "_base.jpg")
            fixture_glb(glb, [tex.name])
            tex.write_bytes(b"new")
            files = {p.name: dict(bytes=p.stat().st_size, sha256=bake.digest(p)) for p in (glb, tex)}
            entry = dict(files=files, hardpoints={}, pc_path=f"godot/assets/ships/{code}/")
            bake.atomic_json(folder / "manifest_entry.json", entry)
            bake.atomic_json(folder / (code + "_check.json"), dict(ok=True, problems=[], hardpoints={}))
            bake.atomic_json(folder / (code + "_export.json"),
                             dict(ship=name, code=code, unbaked=False, manifest=entry, files=files))
            bake.atomic_json(folder / "timings.json", dict(reference=1))
            (folder / "contact.png").write_bytes(b"proof")
            (folder / "log_reference.txt").write_text("Cached shape reference from " + name + "_b0.npz")
            cell = bake.read(self.recipes / (name + ".json"))["cell"]
            (folder / "log_detail.txt").write_text("PASS detail check")
            (folder / "log_export_selftest.txt").write_text("PASS the export check fails when it should")
            (folder / "log_export_check.txt").write_text(f"PASS {code} game export\n" + "\n".join(
                f"[check] stage 5 source {cell}_{a}_{r}.png: PNG"
                for a in ("hull", "parts") for r in ("normal", "orm")))
            row = dict(ship=name, code=code, git_sha=PIN, blender=bake.VERSION, gpu="fixture",
                       inputs=inputs[name], sha256=bake.inventory(folder))
            bake.atomic_json(folder / ".done.json", row)
            saved[name] = row
            bake.atomic_json(self.game / f"assets/ships/{code}/{code}.glb", "old")
            for scene in publish.SCENES:
                bake.atomic_json(self.game / scene.format(c=code), "old scene")
        bake.write_run(self.run, PIN, targets, saved, inputs, purpose="final")
        for rel in (publish.ASSET, publish.CACHE):
            bake.atomic_json(self.game / rel, dict(ships={c: {"old": True} for c in TARGETS.values()}))
        self.before = self.state()

    def state(self):
        return {str(p.relative_to(self.game)): p.read_bytes() for base in ("assets", "gen")
                for p in (self.game / base).rglob("*") if p.is_file()}

    def plan(self, selection="deathless", commit=PIN, approval_ref=None):
        return colab.plan_publish(self.review, self.run, selection, self.recipes, commit, approval_ref)

    def run_batch(self, plan, fail=None, cache_result=None, diagnostic=""):
        lock = merge.project_lock

        def check(script, args, label, marker):
            self.calls.append(label)
            with self.assertRaisesRegex(RuntimeError, "another ship install"):
                with lock(self.game):
                    self.fail("Install lock was free during " + label)
            if script == "build_assets.gd":
                root = Path(args[-1]) if "--ships" in args else self.game / "assets/ships"
                cache = bake.read(self.game / publish.CACHE)
                for folder in root.iterdir():
                    code = folder.name
                    if not (folder / (code + ".glb")).is_file():
                        continue
                    if label == "ships_cache":
                        self.refreshed.add(code)
                    cache["ships"][code] = {"new": True}
                    for scene in publish.SCENES:
                        path = self.game / scene.format(c=code)
                        if code == "STALE" and "wreck" in scene:
                            path.unlink(missing_ok=True)
                        else:
                            bake.atomic_json(path, "new scene")
                if label == "ships_cache":
                    cache.update(cache_result or {})
                bake.atomic_json(self.game / publish.CACHE, cache)
            if label == fail:
                raise RuntimeError("forced failure")
            return (diagnostic if label == "ships_cache" else "") + marker

        colab.publish_batch(self.review, merge, self.run, self.game, self.work, "stamp", plan, check)

    def test_partial_selection_and_variant_undo(self):
        plan = self.plan()
        self.assertEqual(plan, self.plan(",".join(TARGETS)))
        self.run_batch(plan)
        self.assertEqual(self.refreshed, set(TARGETS.values()))
        self.assertEqual(self.calls, ["D21_23_install_cache", "D21_23_install", "d_harvester_t_install_cache",
                                     "d_harvester_t_install", "ships_cache", "D21_23_published",
                                     "d_harvester_t_published"])
        for name, code in TARGETS.items():
            self.assertEqual((self.game / f"assets/ships/{code}/{code}.glb").read_bytes(),
                             (self.run / name / (code + ".glb")).read_bytes())
        kept = self.game / "_replaced/d_harvester_t_stamp"
        self.assertIn(b"d_harvester_t", (kept / "UNDO_d_harvester_t.bat").read_bytes())
        base = publish.state(self.game, "D21_23")
        publish.undo(self.game, "d_harvester_t", kept)
        self.assertEqual(publish.state(self.game, "d_harvester_t"), bake.read(kept / "before.json"))
        self.assertEqual(publish.state(self.game, "D21_23"), base)

    def test_final_at_matching_pin_without_approval(self):
        with patch.object(subprocess, "check_output") as github:
            self.assertEqual(self.plan()["purpose"], "final")
            github.assert_not_called()

    def test_review_and_legacy_need_the_approval_before_backup(self):
        path = self.run / "run_manifest.json"
        run = bake.read(path)
        for legacy in (False, True):
            if legacy:
                del run["purpose"]
            else:
                run["purpose"] = "review"
            bake.atomic_json(path, run)
            with patch.object(subprocess, "check_output") as github:
                for ref in (None, "#3245", APPROVAL.split("#")[0], APPROVAL.replace("3245", "3804"),
                            APPROVAL.replace("voidsworn", "other"), APPROVAL + "extra"):
                    with self.assertRaisesRegex(ValueError, "--approval-ref"):
                        self.run_batch(self.plan(approval_ref=ref))
                github.assert_not_called()
                github.return_value = comment()
                plan = self.plan(approval_ref=APPROVAL)
                self.assertEqual(plan["purpose"], "review")
                self.assertEqual(plan["approval_ref"], APPROVAL)
                github.assert_called_once_with(["gh", "api", "repos/rcbailey12/voidsworn/issues/comments/12345"],
                                               timeout=30)
        run["purpose"] = "other"
        bake.atomic_json(path, run)
        with self.assertRaisesRegex(ValueError, "Invalid run purpose"):
            self.run_batch(self.plan(approval_ref=APPROVAL))
        self.assertFalse((self.game / "_replaced").exists())
        self.assertEqual(self.calls, [])
        self.assertEqual(self.state(), self.before)

    def test_comment_must_cover_the_selected_ships_and_bake(self):
        path = self.run / "run_manifest.json"
        bake.atomic_json(path, dict(bake.read(path), purpose="review"))
        one_ship = comment(f"Ryan R547 OK {PIN} deathless_E12")
        with patch.object(subprocess, "check_output") as github:
            for reply in (comment(user="outside"), comment(url=APPROVAL.replace("3245", "3804")),
                          comment("Still waiting for Ryan's OK"), comment("Ryan R547 OK " + "b" * 40 + " deathless"),
                          one_ship):
                github.return_value = reply
                with self.assertRaises(ValueError):
                    self.run_batch(self.plan(approval_ref=APPROVAL))
            github.return_value = one_ship
            self.assertEqual(len(self.plan("deathless_E12", approval_ref=APPROVAL)["ships"]), 1)
        self.assertFalse((self.game / "_replaced").exists())

    def test_review_checks_every_ship_at_the_publish_pin(self):
        path = self.run / "run_manifest.json"
        bake.atomic_json(path, dict(bake.read(path), purpose="review"))
        later = "b" * 40
        with patch.object(subprocess, "check_output", return_value=comment()), patch.object(colab, "load_module") as load:
            stale = load.return_value
            stale.git.return_value = PIN
            stale.judge.side_effect = [("CHECKS", {}), ("PICTURES", {})]
            plan = self.plan(commit=later, approval_ref=APPROVAL)
            self.assertEqual((plan["pin"], plan["publish_pin"]), (PIN, later))
            self.assertEqual(stale.judge.call_args_list, [call(name, PIN, later) for name in TARGETS])
            stale.judge.side_effect = [("CURRENT", {}), ("REBAKE", {})]
            with self.assertRaisesRegex(ValueError, "deathless_E12_turreted.*REBAKE"):
                self.run_batch(self.plan(commit=later, approval_ref=APPROVAL))
            stale.git.return_value = "c" * 40
            with self.assertRaisesRegex(ValueError, "ancestor"):
                self.plan(commit=later, approval_ref=APPROVAL)
        self.assertFalse((self.game / "_replaced").exists())
        self.assertEqual(self.state(), self.before)

    def test_current_summary_cannot_clear_rebake(self):
        path = self.run / "run_manifest.json"
        bake.atomic_json(path, dict(bake.read(path), purpose="review"))
        proof = self.work / "production proof.json"
        later = "b" * 40
        name = "deathless_E12"
        prod = (8192, 64)
        status, why = stale_bakes.prove_verdict([], prod, prod)
        proxy_status, proxy_why = stale_bakes.prove_verdict([], (512, 4), prod)
        row = dict(ship=name, pin=PIN, status=status, why=why)
        report = dict(pin=later, rows=[row])

        # Both pins and the production success sentence match, but the report has no export hashes.
        self.assertEqual(status, "CURRENT")
        bake.atomic_json(proof, report)
        result = subprocess.run(
            [sys.executable, "-B", colab.__file__, self.run, name, later, self.game, self.work,
             "20261213_120000", "mirror", "godot", "watchdog", "--approval-ref", APPROVAL, "--proof", proof],
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("unrecognized arguments: --proof", result.stderr)

        def refuse_summary(summary, selection=name):
            bake.atomic_json(proof, summary)
            with self.assertRaisesRegex(TypeError, "unexpected keyword argument 'proof'"):
                colab.plan_publish(self.review, self.run, selection, self.recipes, later, APPROVAL, proof=proof)

        with (
            patch.object(subprocess, "check_output", return_value=comment()) as github,
            patch.object(colab, "load_module", return_value=stale_bakes),
            patch.object(stale_bakes, "git", return_value=PIN),
            patch.object(stale_bakes, "judge", return_value=("REBAKE", {})) as judge,
            patch.object(stale_bakes, "production", return_value=prod) as production,
        ):
            for wrong in (dict(ship="deathless_E12_turreted"), dict(pin=later), dict(status="REBAKE"),
                          dict(why=""), dict(status=proxy_status, why=proxy_why), dict(why=proxy_why),
                          dict(why=why.replace("8192 px x64", "512 px x4")),
                          dict(why=why.replace("8192", "4096")), dict(why=why.replace("x64", "x4"))):
                with self.subTest(wrong=wrong):
                    refuse_summary(dict(report, rows=[dict(row, **wrong)]))
            for bad_report in (dict(report, pin=PIN), dict(report, rows=[None]), dict(report, rows=[row, row])):
                with self.subTest(report=bad_report):
                    refuse_summary(bad_report)
            refuse_summary(report, "deathless")
            production.side_effect = lambda ship, rev: prod if rev == PIN else (4096, 64)
            refuse_summary(report)
            production.side_effect = None
            github.return_value = comment("Still waiting for Ryan's OK")
            with self.assertRaisesRegex(ValueError, "No Ryan R547 OK"):
                self.run_batch(self.plan(name, later, APPROVAL))
            judge.assert_not_called()
            github.return_value = comment(f"Ryan R547 OK {PIN} {name}")
            refuse_summary(report)
            with self.assertRaisesRegex(ValueError, "deathless_E12.*REBAKE"):
                self.run_batch(self.plan(name, later, APPROVAL))
            judge.assert_called_once_with(name, PIN, later)
        self.assertFalse((self.game / "_replaced").exists())
        self.assertEqual(self.calls, [])
        self.assertEqual(self.state(), self.before)

    def test_resolution_test_refused_before_backup_or_install(self):
        path = self.run / "run_manifest.json"
        run = bake.read(path)
        for purpose, size in (("final", 8192), ("final", None), ("review", 8192)):
            with self.subTest(purpose=purpose, size=size):
                run["purpose"] = purpose
                run["bake_res_override"] = size
                bake.atomic_json(path, run)
                with patch.object(subprocess, "check_output") as github, self.assertRaises(ValueError) as error:
                    self.run_batch(self.plan(approval_ref=APPROVAL))
                github.assert_not_called()
                self.assertEqual(str(error.exception),
                                 f"resolution test (bake_res_override {size}): pictures only, never publish")
                self.assertFalse((self.game / "_replaced").exists())
                self.assertEqual(self.calls, [])
                self.assertEqual(self.state(), self.before)

    def test_refusals_before_install(self):
        with self.assertRaisesRegex(ValueError, "station production"):
            self.plan("station")
        with self.assertRaisesRegex(ValueError, "Every requested"):
            self.plan("deathless_E12,voidsworn_S10")
        with self.assertRaisesRegex(ValueError, "bake pin"):
            self.plan(commit="b" * 40)
        with patch.object(subprocess, "check_output", return_value="b" * 40):
            with self.assertRaisesRegex(ValueError, "not on main"):
                colab.pin_tools("mirror", PIN, self.work)
        (self.run / "deathless_E12/D21_23.glb").write_bytes(b"wrong")
        with self.assertRaises(subprocess.CalledProcessError):
            self.plan()
        self.assertEqual(self.state(), self.before)

    def test_conflicting_export_hash_even_with_updated_receipt(self):
        folder = self.run / "deathless_E12"
        report = folder / "D21_23_export.json"
        export = bake.read(report)
        export["files"]["D21_23.glb"]["sha256"] = "0" * 64
        bake.atomic_json(report, export)
        run = bake.read(self.run / "run_manifest.json")
        row = run["completed"][folder.name]
        row["sha256"][report.name] = bake.digest(report)
        bake.atomic_json(folder / ".done.json", row)
        bake.atomic_json(self.run / "run_manifest.json", run)
        with self.assertRaisesRegex(ValueError, "Export and receipt disagree"):
            self.plan()

    def test_second_install_failure(self):
        with self.assertRaisesRegex(RuntimeError, "forced failure"):
            self.run_batch(self.plan(), "d_harvester_t_install")
        self.assertEqual(self.state(), self.before)

    def test_second_ship_changed_after_verification(self):
        plan = self.plan()
        (self.run / "deathless_E12_turreted/d_harvester_t_base.jpg").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "changed after verification"):
            self.run_batch(plan)
        self.assertEqual(self.state(), self.before)

    def test_batch_cache_failure(self):
        with self.assertRaisesRegex(RuntimeError, "forced failure"):
            self.run_batch(self.plan(), "ships_cache")
        self.assertEqual(self.state(), self.before)

    def test_late_readback_failure_preserves_unselected_ship(self):
        bake.atomic_json(self.game / "assets/ships/STALE/STALE.glb", "changed source")
        for scene in publish.SCENES:
            bake.atomic_json(self.game / scene.format(c="STALE"), "stale scene")
        for rel in (publish.ASSET, publish.CACHE):
            manifest = bake.read(self.game / rel)
            manifest["ships"]["STALE"] = {"src": "old stamp"}
            bake.atomic_json(self.game / rel, manifest)
        before = self.state()
        with self.assertRaisesRegex(RuntimeError, "forced failure"):
            self.run_batch(self.plan(), "d_harvester_t_published")
        self.assertIn("ships_cache", self.calls)
        after = self.state()
        for path, data in before.items():
            self.assertEqual(after.get(path), data, path)
        self.assertEqual(after.keys(), before.keys())
        self.assertFalse(list((self.game / "_replaced").glob("*/after.json")))

    def test_unselected_empty_source_stamp_stops_before_pruning(self):
        cache = bake.read(self.game / publish.CACHE)
        cache["ships"]["STALE"] = {"src": "{}"}
        bake.atomic_json(self.game / publish.CACHE, cache)
        before = self.state()
        with self.assertRaisesRegex(ValueError, "Empty source stamp"):
            self.run_batch(self.plan())
        self.assertEqual(self.calls, [])
        self.assertEqual(self.state(), before)

    def test_exit_zero_incomplete_cache(self):
        self.assert_cache_rejected({"complete": False})

    def test_exit_zero_import_failures(self):
        self.assert_cache_rejected({"complete": True, "import_failures": ["D21_23_damage"]})

    def test_exit_zero_import_diagnostic(self):
        self.assert_cache_rejected({}, "[assets] stale part prune skipped: imports failed this run: D21_23\n")

    def assert_cache_rejected(self, result, diagnostic=""):
        with self.assertRaisesRegex(RuntimeError, "ships_cache"):
            self.run_batch(self.plan(), cache_result=result, diagnostic=diagnostic)
        self.assertEqual(self.calls[-1], "ships_cache")
        self.assertFalse(list((self.game / "_replaced").glob("*/after.json")))
        self.assertEqual(self.state(), self.before)


if __name__ == "__main__":
    unittest.main()
