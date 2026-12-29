"""CPU-only offline tests for the Colab Drive Queue Loop (Issue #5107)."""
import concurrent.futures, contextlib, io, subprocess, sys, tempfile, threading, time, unittest, unittest.mock
from pathlib import Path
sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path: sys.path.insert(0, str(HERE))
import colab_bake_runner as bake, colab_bake_selftest as bake_test, colab_queue as q  # noqa: E402
PIN, NAME, CODE = "a" * 40, "voidsworn_S10", "V16_37"
class QueueTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.drive, self.inputs = self.root / "My Drive", self.root / "My Drive/voidsworn_inputs"
        self.inputs.mkdir(parents=True)
        (self.inputs / f"{NAME}_b0.npz").write_bytes(b"reference")
        self.enterContext(contextlib.redirect_stdout(io.StringIO()))
    def fake_bake(self, _cmd, spec, out_dir):
        files, refs = bake_test.Tests.fake_build(None, NAME, CODE, self.inputs, Path(self.enterContext(tempfile.TemporaryDirectory())))
        bake.write_run(out_dir, pin := spec["pin"] or PIN, {NAME: CODE}, {NAME: bake.save_result(out_dir, NAME, CODE, pin, "L4", files, refs)}, {NAME: refs}, bake_res=spec.get("bake_res"), purpose=spec["purpose"])
        return "FAKE BAKE OK\n"
    def _race(self, n, fn):
        bar = threading.Barrier(n)
        def run_one(idx):
            bar.wait()
            return fn(idx)
        with concurrent.futures.ThreadPoolExecutor(n) as pool: return list(pool.map(run_one, range(n)))
    def test_notebook_claims_stale_lease_and_loop(self):
        c3, c5, c6 = ("".join(bake.read(HERE / "voidsworn_a100_bulk_bake.ipynb")["cells"][i]["source"]) for i in (2, 4, 5))
        self.assertTrue(all(t in c3 for t in ('QUEUE_MODE = False #@param {type:"boolean"}', 'MAX_SHIPS_PER_TAB = 5 #@param {type:"integer"}', 'LEASE_MINUTES = 90 #@param {type:"integer"}', "tools/colab/colab_queue.py", "--lease-minutes")) and "START_BAKE = False" in c5 and 'globals().get("QUEUE_MODE")' in c6)
        rdirs = q.queue_dirs(race_drv := self.root / "race")
        q.enqueue(race_drv, "race_job", "voidsworn", NAME, pin=PIN)
        self.assertEqual(q.run_loop(race_drv, pin=PIN, max_ships=2, dry_run=True), dict(done=[], failed=[], ships=0))
        [(jid, claim)] = [c for c in self._race(3, lambda i: q.claim_next(race_drv, f"tab-{i}", "L4", 60)) if c]
        cp = rdirs["active"] / f"{jid}.claim.json"
        self.assertTrue(not (rdirs["pending"] / "race_job.json").exists() and q.owns_claim(cp, claim["worker_id"], claim["nonce"]) and q.claim_next(race_drv, "tab-fresh", "L4", 60) is None)
        claim["heartbeat_utc"], claim["lease_sec"] = q.utc_now(time.time() - 700), 60
        q.replace_json(cp, claim)
        [(r_jid, r_claim)] = [c for c in self._race(3, lambda i: q.claim_next(race_drv, f"rescue-{i}", "L4", 600)) if c]
        self.assertEqual((r_jid, r_claim["taken_over_from"], (rdirs["active"] / f"{jid}.takeover.lock").exists(), q.owns_claim(cp, claim["worker_id"], claim["nonce"])), (jid, claim["worker_id"], False, False))
        for k in range(3): q.enqueue(self.root / "par", f"par_{k}", "voidsworn", NAME, pin=PIN)
        def drain(i): return [c[0] for c in iter(lambda: q.claim_next(self.root / "par", f"m-{i}", "L4", 60), None)]
        self.assertEqual(sorted(j for batch in self._race(3, drain) for j in batch), ["par_0", "par_1", "par_2"])
        dirs = q.queue_dirs(self.drive)
        for jid in ("j1_fail", "j2_ok", "j3_ok", "j4_left"): q.enqueue(self.drive, jid, "voidsworn", NAME, pin=PIN)
        def runner(cmd, spec, out_dir):
            if spec["job_id"] == "j1_fail": raise RuntimeError("shader fail")
            if spec["job_id"] == "j4_left": q.replace_json(dirs["active"] / "j4_left.claim.json", q._mk_claim("j4_left", "other", "L4", 600, spec))
            return self.fake_bake(cmd, spec, out_dir)
        res = q.run_loop(self.drive, pin=PIN, max_ships=2, lease_sec=60, worker_id="tab-1", gpu="L4", runner_fn=runner)
        self.assertEqual((res["failed"], res["done"], res["ships"], [p.name for p in dirs["pending"].iterdir()], list(dirs["active"].iterdir())), (["j1_fail"], ["j2_ok", "j3_ok"], 2, ["j4_left.json"], []))
        self.assertTrue((dirs["failed"] / "j1_fail.json").is_file() and "shader fail" in (dirs["failed"] / "j1_fail.log").read_text() and bake.read(dirs["done"] / "j2_ok.json")["out_dir"] == "voidsworn_bakes/j2_ok")
        bake.verify(self.drive / "voidsworn_bakes/j2_ok", pin=PIN, targets={NAME: CODE}, inputs=self.inputs)
        self.assertEqual((q.run_loop(self.drive, pin=PIN, max_ships=1, worker_id="tab-1", gpu="L4", runner_fn=runner), (dirs["active"] / "j4_left.claim.json").is_file(), (dirs["done"] / "j4_left.json").exists()), (dict(done=[], failed=[], ships=0), True, False))
    def test_security_drive_detect_cli_and_bat(self):
        for bad in ("../evil", "a/b", r"a\b", "C:x", "bad.id", "", "x" * 65): self.assertRaises(ValueError, q.enqueue, self.drive, bad, "voidsworn", NAME)
        for bd in (self.root / "build/export/out", self.root / "build/godot/ships", self.root / "Godot/app_userdata/Voidsworn"): self.assertRaisesRegex(ValueError, "forbidden", q.pull, self.drive, bd)
        (q.queue_dirs(self.root / "sym")["pending"] / "sym_job.json").write_text('{"job_id":"sym_job"}', encoding="utf-8")
        with unittest.mock.patch.object(Path, "is_symlink", autospec=True, side_effect=lambda p: p.name == "sym_job.json"): self.assertIsNone(q.claim_next(self.root / "sym", "tab-s", "L4"))
        d1, d2, d3, uh = (self.root / n for n in ("D/My Drive", "E/My Drive", "F/My Drive", "u"))
        for folder in (d1, d2, d2 / q.QUEUE_DIR, uh / "Google Drive/My Drive"): folder.mkdir(parents=True)
        for kw, want in ((dict(explicit=d1, drive_candidates=[d2]), d1), (dict(drive_candidates=[d1, d2, d3], user_home=uh), d2), (dict(drive_candidates=[d3, d1], user_home=uh), d1), (dict(drive_candidates=[d3], user_home=uh), uh / "Google Drive/My Drive")): self.assertEqual(q.detect_drive_root(**kw), want)
        self.assertRaises(ValueError, q.detect_drive_root, drive_candidates=[d3], user_home=self.root / "none")
        def cli(*args): return subprocess.run([sys.executable, "-I", "-B", str(HERE / "colab_queue.py"), "--drive-root", str(self.drive), *args], capture_output=True, text=True)
        enq = ("--enqueue", "--job-id", "rt_1", "--faction", "voidsworn", "--ships", NAME, "--pin", PIN)
        self.assertEqual((cli(*enq).returncode, cli(*enq).returncode != 0, "pending=1 active=0" in cli("--status").stdout), (0, True, True))
        q.run_loop(self.drive, pin=PIN, max_ships=1, worker_id="tab-rt", gpu="L4", runner_fn=self.fake_bake)
        self.assertIn("PULLED rt_1", cli("--pull", "--dest", str(self.root / "pulled")).stdout)
        bake.verify(self.root / "pulled/rt_1", pin=PIN, targets={NAME: CODE}, inputs=self.inputs)
        (self.drive / "voidsworn_bakes/rt_1" / NAME / "contact.png").write_bytes(b"corrupted")
        self.assertNotEqual(cli("--pull", "--dest", str(self.root / "pulled2")).returncode, 0)
        bat = (HERE / "DRIVE_QUEUE_HELPER.bat").read_bytes()
        self.assertTrue(b"\r\n" in bat and b"\n" not in bat.replace(b"\r\n", b"") and all(t in bat for t in (b"-I -B", b"D E F G", b"--status", b"--enqueue", b"--pull")) and not any(t in bat.lower() for t in (b"build\\export", b"build\\godot", b"app_userdata")))
if __name__ == "__main__": unittest.main(verbosity=2)
