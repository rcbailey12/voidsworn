"""CPU-only offline tests for the Colab Drive Queue Loop (Issue #5107)."""
import contextlib, io, subprocess, sys, tempfile, threading, time, unittest
from pathlib import Path
from unittest.mock import patch
sys.dont_write_bytecode = True; HERE = Path(__file__).resolve().parent; (sys.path.insert(0, str(HERE)) if str(HERE) not in sys.path else None)
import colab_bake_runner as bake, colab_bake_selftest as bake_test, colab_queue as q
PIN, NAME, CODE = "a" * 40, "voidsworn_S10", "V16_37"
class QueueTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup); self.root, self.drive = Path(tmp.name), Path(tmp.name) / "My Drive"
        self.inputs = self.drive / "voidsworn_inputs"; self.inputs.mkdir(parents=True); (self.inputs / f"{NAME}_b0.npz").write_bytes(b"reference"); self.output = self.enterContext(contextlib.redirect_stdout(io.StringIO()))
    def fake_bake(self, _cmd, spec, out_dir):
        targets, pin, done, pins = bake.select(spec["faction"], spec["ships"]), spec["pin"] or PIN, {}, {}
        for name, code in targets.items():
            st = self.root / f"st_{spec['job_id']}_{name}"; st.mkdir(parents=True, exist_ok=True); files, refs = bake_test.Tests.fake_build(None, name, code, self.inputs, st); done[name], pins[name] = bake.save_result(out_dir, name, code, pin, "L4", files, refs), refs
        bake.write_run(out_dir, pin, targets, done, pins, bake_res=spec.get("bake_res"), purpose=spec["purpose"]); return "FAKE BAKE OK\n"
    def _race(self, n, fn):
        bar, out = threading.Barrier(n), []; ts = [threading.Thread(target=lambda i=i: (bar.wait(), out.append(fn(i)))) for i in range(n)]; [t.start() for t in ts]; [t.join() for t in ts]; return out
    def test_notebook_and_dry_run(self):
        nb = bake.read(HERE / "voidsworn_a100_bulk_bake.ipynb"); c3, c5, c6 = ("".join(nb["cells"][i]["source"]) for i in (2, 4, 5))
        self.assertTrue(all(t in c3 for t in ('QUEUE_MODE = False #@param {type:"boolean"}', 'MAX_SHIPS_PER_TAB = 5 #@param {type:"integer"}', 'LEASE_MINUTES = 90 #@param {type:"integer"}', "tools/colab/colab_queue.py", "--lease-minutes")) and "START_BAKE = False" in c5 and 'globals().get("QUEUE_MODE")' in c6)
        q.enqueue(self.drive, "dry_1", "voidsworn", NAME, pin=PIN); self.assertEqual(q.run_loop(self.drive, pin=PIN, max_ships=2, dry_run=True), dict(done=[], failed=[], ships=0))
        self.assertTrue((self.drive / q.QUEUE_DIR / "pending/dry_1.json").is_file() and not list((self.drive / q.QUEUE_DIR / "active").iterdir()))
    def test_atomic_3_worker_claim_and_stale_lease(self):
        q.enqueue(self.drive, "race_job", "voidsworn", NAME, pin=PIN); winners = [c for c in self._race(3, lambda i: q.claim_next(self.drive, f"tab-{i}", "L4", 60)) if c]
        self.assertEqual(len(winners), 1); jid, claim, err = winners[0]; cp = self.drive / q.QUEUE_DIR / f"active/{jid}.claim.json"
        self.assertTrue(err is None and not (self.drive / q.QUEUE_DIR / "pending/race_job.json").exists() and q.owns_claim(cp, claim["worker_id"], claim["nonce"]) and q.claim_next(self.drive, "tab-fresh", "L4", 60) is None)
        claim["heartbeat_utc"] = q.utc_now(time.time() - 700); claim["lease_sec"] = 60; q.replace_json(cp, claim)
        rescuers = [c for c in self._race(3, lambda i: q.claim_next(self.drive, f"rescue-{i}", "L4", 600)) if c]
        self.assertEqual((len(rescuers), rescuers[0][1]["taken_over_from"]), (1, claim["worker_id"]))
        self.assertFalse((self.drive / q.QUEUE_DIR / f"active/{jid}.takeover.lock").exists() or q.owns_claim(cp, claim["worker_id"], claim["nonce"]))
        for k in range(3): q.enqueue(self.drive, f"par_{k}", "voidsworn", NAME, pin=PIN)
        got = []; self._race(3, lambda i: [got.append(c[0]) for c in iter(lambda: q.claim_next(self.drive, f"m-{i}", "L4", 60), None)]); self.assertEqual(sorted(got), ["par_0", "par_1", "par_2"])
    def test_loop_success_failure_continue_and_max_ships(self):
        for jid in ("j1_fail", "j2_ok", "j3_ok", "j4_left"): q.enqueue(self.drive, jid, "voidsworn", NAME, pin=PIN)
        res = q.run_loop(self.drive, pin=PIN, max_ships=2, lease_sec=60, worker_id="tab-1", gpu="L4", runner_fn=lambda c, s, o: (_ for _ in ()).throw(RuntimeError("shader fail")) if s["job_id"] == "j1_fail" else self.fake_bake(c, s, o))
        dirs = q.queue_dirs(self.drive)
        self.assertEqual((res["failed"], res["done"], res["ships"], [p.name for p in dirs["pending"].iterdir()], list(dirs["active"].iterdir()), bake.read(dirs["done"] / "j2_ok.json")["out_dir"]), (["j1_fail"], ["j2_ok", "j3_ok"], 2, ["j4_left.json"], [], "voidsworn_bakes/j2_ok"))
        self.assertTrue((dirs["failed"] / "j1_fail.json").is_file() and "shader fail" in (dirs["failed"] / "j1_fail.log").read_text()); bake.verify(self.drive / "voidsworn_bakes/j2_ok", pin=PIN, targets={NAME: CODE}, inputs=self.inputs)
        def steal(c, s, o): q.replace_json(dirs["active"] / "j4_left.claim.json", q._mk_claim("j4_left", "other", "L4", 600, s)); return self.fake_bake(c, s, o)
        self.assertEqual((q.run_loop(self.drive, pin=PIN, max_ships=1, worker_id="tab-1", gpu="L4", runner_fn=steal), (dirs["active"] / "j4_left.claim.json").is_file(), (dirs["done"] / "j4_left.json").exists()), (dict(done=[], failed=[], ships=0), True, False))
    def test_security_and_windows_drive_detect(self):
        for bad in ("../evil", "a/b", r"a\b", "C:x", "bad.id", "", "x" * 65): self.assertRaises(ValueError, q.enqueue, self.drive, bad, "voidsworn", NAME)
        for bd in (self.root / "build/export/out", self.root / "build/godot/ships", self.root / "Godot/app_userdata/Voidsworn"): self.assertRaisesRegex(ValueError, "forbidden", q.pull, self.drive, bd)
        (q.queue_dirs(self.drive)["pending"] / "sym_job.json").write_text('{"job_id":"sym_job"}', encoding="utf-8")
        with patch.object(Path, "is_symlink", autospec=True, side_effect=lambda p: p.name == "sym_job.json"): self.assertIsNone(q.claim_next(self.drive, "tab-s", "L4"))
        d1, d2, d3, uh = (self.root / n for n in ("D/My Drive", "E/My Drive", "F/My Drive", "u")); d1.mkdir(parents=True); d2.mkdir(parents=True); (d2 / q.QUEUE_DIR).mkdir(); (uh / "Google Drive/My Drive").mkdir(parents=True)
        self.assertEqual((q.detect_drive_root(explicit=d1, drive_candidates=[d2]), q.detect_drive_root(drive_candidates=[d1, d2, d3], user_home=uh), q.detect_drive_root(drive_candidates=[d3, d1], user_home=uh), q.detect_drive_root(drive_candidates=[d3], user_home=uh)), (d1, d2, d1, uh / "Google Drive/My Drive"))
        self.assertRaises(ValueError, q.detect_drive_root, drive_candidates=[d3], user_home=self.root / "none")
    def test_cli_roundtrip_and_bat(self):
        cli = lambda *a: subprocess.run([sys.executable, "-I", "-B", str(HERE / "colab_queue.py"), "--drive-root", str(self.drive), *a], capture_output=True, text=True)
        self.assertEqual((cli("--enqueue", "--job-id", "rt_1", "--faction", "voidsworn", "--ships", NAME, "--pin", PIN).returncode, cli("--enqueue", "--job-id", "rt_1", "--faction", "voidsworn", "--ships", NAME, "--pin", PIN).returncode != 0), (0, True))
        self.assertIn("pending=1 active=0", cli("--status").stdout); q.run_loop(self.drive, pin=PIN, max_ships=1, worker_id="tab-rt", gpu="L4", runner_fn=self.fake_bake)
        dest = self.root / "pulled"; self.assertIn("PULLED rt_1", cli("--pull", "--dest", str(dest)).stdout); bake.verify(dest / "rt_1", pin=PIN, targets={NAME: CODE}, inputs=self.inputs)
        (self.drive / "voidsworn_bakes/rt_1" / NAME / "contact.png").write_bytes(b"corrupted"); self.assertNotEqual(cli("--pull", "--dest", str(self.root / "pulled2")).returncode, 0)
        bat = (HERE / "DRIVE_QUEUE_HELPER.bat").read_bytes()
        self.assertTrue(b"\r\n" in bat and b"\n" not in bat.replace(b"\r\n", b"") and all(t in bat for t in (b"-I -B", b"D E F G", b"--status", b"--enqueue", b"--pull")) and not any(t in bat.lower() for t in (b"build\\export", b"build\\godot", b"app_userdata")))
if __name__ == "__main__":
    res = unittest.main(verbosity=2, exit=False).result; sys.exit(1) if not res.wasSuccessful() else print(f"PASS {res.testsRun} CPU-only Drive queue checks")
