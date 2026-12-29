"""CPU-only offline tests for the Colab Drive Queue Loop (Issue #5107)."""
import concurrent.futures, contextlib, io, os, subprocess, sys, tempfile, time, unittest
from unittest.mock import patch
sys.dont_write_bytecode = True
if (HERE := os.path.dirname(os.path.abspath(__file__))) not in sys.path: sys.path.insert(0, HERE)
import colab_bake_runner as bake, colab_bake_selftest as bake_test, colab_queue as q  # noqa: E402
PIN_A, PIN_B, S1, C1, S2 = "a" * 40, "b" * 40, "voidsworn_S10", "V16_37", "voidsworn_S11"
class QueueTests(unittest.TestCase):
    def setUp(self):
        self.root, self.inputs = q.Path(self.enterContext(tempfile.TemporaryDirectory())), q.Path(self.enterContext(tempfile.TemporaryDirectory()))
        for s in (S1, S2): (self.inputs / f"{s}_b0.npz").write_bytes(b"reference")
        self.out = io.StringIO()
        self.enterContext(contextlib.redirect_stdout(self.out))
    def _put(self, drv, jid, ships=S1, pin=PIN_A, purpose="review"):
        q.replace_json(q.queue_dirs(drv)["pending"] / f"{jid}.json", dict(job_id=jid, faction="voidsworn", ships=ships, purpose=purpose, strict=True, pin=pin))
        return q.queue_dirs(drv)
    def _run(self, drv, **kw): return q.run_loop(drv, **{**dict(pin=PIN_A, runner_fn=self.fake_bake, inputs_dir=self.inputs), **kw})
    def fake_bake(self, _cmd, spec, out_dir, only=None):
        if spec["job_id"] == "c1_fail": raise RuntimeError("boom")
        pin, tgts, done, pins = spec["pin"] or PIN_A, bake.select(spec["faction"], spec["ships"]), {}, {}
        for n, c in ((n, c) for n, c in tgts.items() if not only or n in only):
            f, r = bake_test.Tests.fake_build(None, n, c, self.inputs, q.Path(self.enterContext(tempfile.TemporaryDirectory())))
            done[n], pins[n] = bake.save_result(out_dir, n, c, pin, "L4", f, r), r
        bake.write_run(out_dir, pin, tgts, done, pins, purpose=spec["purpose"])
    def test_queue_loop_end_to_end(self):
        c3, c5, c6 = ("".join(bake.read(q.Path(HERE) / "voidsworn_a100_bulk_bake.ipynb")["cells"][i]["source"]) for i in (2, 4, 5))
        toks = ("QUEUE_MODE = False", "MAX_SHIPS_PER_TAB = 5", "LEASE_MINUTES = 90", "TAB_INDEX = 1", "TAB_COUNT = 1", "--tab-index", "--tab-count")
        self.assertTrue(all(t in c3 for t in toks) and "START_BAKE = False" in c5 and 'globals().get("QUEUE_MODE")' in c6)
        d0 = self._put(p0 := self.root / "d0", "prev_1")
        self.assertTrue(not self._run(p0, dry_run=True)["done"] and "PREVIEW READY prev_1" in self.out.getvalue() and not any(d0["active"].iterdir()))
        for bad in ("../evil", "a/b", "bad.id"): self.assertRaises(ValueError, q.validate_spec, dict(job_id=bad, faction="voidsworn", ships=S1))
        with patch.object(q.Path, "is_symlink", autospec=True, side_effect=lambda p: p.stem == "prev_1"): self.assertIsNone(q.claim_next(p0, "s", PIN_A))
        def on_lock(d, jid, wid, ls, *a, _orig=q._job_lock, **kw):
            if wid == "B": self.assertEqual(self._run(p0, worker_id="A")["done"], ["prev_1"])
            return _orig(d, jid, wid, ls, *a, **kw)
        with patch.object(q, "_job_lock", side_effect=on_lock): self.assertIsNone(q.claim_next(p0, "B", PIN_A))
        v1, v2, ids = self.root / "v1", self.root / "v2", [f"sh_{c}" for c in "abcdef"]
        for v, jid in ((v, j) for v in (v1, v2) for j in ids): self._put(v, jid)
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            r1, r2 = [f.result() for f in [pool.submit(self._run, v, max_ships=10, tab_index=i, tab_count=2) for i, v in ((1, v1), (2, v2))]]
        self.assertTrue(set(r1["done"]).isdisjoint(r2["done"]) and set(r1["done"]) | set(r2["done"]) == set(ids))
        for drv, jid in ((d, j) for d, r in ((v1, r1), (v2, r2)) for j in r["done"]): bake.verify(drv / q.BAKES_DIR / jid, PIN_A, {S1: C1}, self.inputs)
        pd = self._put(pin_drv := self.root / "pin", "fin_old", S1, PIN_A, "final")
        self._put(pin_drv, "p_old", f"{S1},{S2}", "")
        self.fake_bake([], {**bake.read(pd["pending"] / "p_old.json"), "pin": PIN_A}, pin_drv / q.BAKES_DIR / "p_old", {S1})
        q.replace_json(pd["active"] / "p_old.claim.json", {**q._mk_claim("p_old", "dead", "L4", 60, PIN_A, None), "heartbeat_utc": "2020-01-01T00:00:00Z"})
        r_new = self._run(pin_drv, pin=PIN_B, worker_id="t-new")
        self.assertEqual((r_new["done"], r_new["failed"], sorted(r_new["skipped"])), ([], [], ["fin_old", "p_old"]))
        self.assertTrue(PIN_A in self.out.getvalue() and (pd["pending"] / "fin_old.json").is_file() and (pd["active"] / "p_old.claim.json").is_file())
        self.assertEqual(sorted(self._run(pin_drv, worker_id="t-old")["done"]), ["fin_old", "p_old"])
        kd, po_k = self._put(kill_drv := self.root / "kill", "kill_j"), kill_drv / q.BAKES_DIR / "kill_j"
        q.replace_json(po_k / "keep.json", {"owner": "succ"})
        cp_k, err_once, orig_r, orig_rep, t0 = kd["active"] / "kill_j.claim.json", iter((0, 1)), bake.read, q.replace_json, time.monotonic()
        def flaky_r(p):
            if p == cp_k and next(err_once, 0): raise OSError("Drive I/O")
            return orig_r(p)
        def track_rep(p, d):
            orig_rep(p, d)
            if p == cp_k and d.get("worker_id") == "w-lost": orig_rep(cp_k, q._mk_claim("kill_j", "succ", "L4", 600, PIN_A, None))
        with patch.object(bake, "read", side_effect=flaky_r), patch.object(q, "replace_json", side_effect=track_rep), \
             patch.object(q, "_runner_cmd", return_value=[sys.executable, "-c", "import time; time.sleep(30)"]):
            r_k = q.run_loop(kill_drv, pin=PIN_A, lease_sec=0.3, worker_id="w-lost", inputs_dir=self.inputs)
        self.assertTrue("HEARTBEAT WARN kill_j" in self.out.getvalue() and time.monotonic() - t0 < 5.0 and not r_k["done"])
        self.assertEqual((bake.read(po_k / "keep.json")["owner"], bake.read(cp_k)["worker_id"], list(po_k.parent.glob("*.tmp"))), ("succ", "succ", []))
        for jid, shp in (("c1_fail", S1), ("c2_big", f"{S1},{S2}"), ("c3_ok", S1)): cd = self._put(cap_drv := self.root / "cap", jid, shp)
        for nm in ("c3_ok.claim.json", "c3_ok.takeover.lock"):
            (p := cd["active"] / nm).touch()
            os.utime(p, (1000000, 1000000))
        rc = self._run(cap_drv, max_ships=1, lease_sec=60, worker_id="w-cap")
        self.assertEqual((rc["failed"], rc["done"], rc["ships"], list(rc["skipped"])), (["c1_fail"], ["c3_ok"], 1, ["c2_big"]))
        self.assertTrue((cd["pending"] / "c2_big.json").is_file() and not any(cd["active"].iterdir()))
        (q.queue_dirs(bd := self.root / "bad")["pending"] / "bad_j.json").write_text("{corrupt", encoding="utf-8")
        self.assertNotEqual(subprocess.run(bake.python(q.__file__, "--run", "--drive-root", bd, "--pin", PIN_A), capture_output=True).returncode, 0)
if __name__ == "__main__": unittest.main(verbosity=2)
