"""CPU-only offline tests for the Colab Drive Queue Loop (Issue #5107)."""
import concurrent.futures, contextlib, io, os, subprocess, sys, tempfile, time, unittest
from unittest.mock import patch
sys.dont_write_bytecode = True
if (HERE := os.path.dirname(os.path.abspath(__file__))) not in sys.path: sys.path.insert(0, HERE)
import colab_bake_runner as bake, colab_bake_selftest as bake_test, colab_queue as q  # noqa: E402
PIN_A, PIN_B, S1, C1, S2, C2 = "a" * 40, "b" * 40, "voidsworn_S10", "V16_37", "voidsworn_S11", "V15_37"
class QueueTests(unittest.TestCase):
    def setUp(self):
        self.root, self.inputs = q.Path(self.enterContext(tempfile.TemporaryDirectory())), q.Path(self.enterContext(tempfile.TemporaryDirectory()))
        for s in (S1, S2): (self.inputs / f"{s}_b0.npz").write_bytes(b"reference")
        self.out, self.baked = io.StringIO(), []
        self.enterContext(contextlib.redirect_stdout(self.out))
    def _put(self, drv, jid, ships=S1, pin=PIN_A, purpose="review"):
        q.replace_json(q.queue_dirs(drv)["pending"] / f"{jid}.json", dict(job_id=jid, faction="voidsworn", ships=ships, purpose=purpose, strict=True, pin=pin))
        return q.queue_dirs(drv)
    def _run(self, drv, **kw): return q.run_loop(drv, **{**dict(pin=PIN_A, runner_fn=self.fake_bake, inputs_dir=self.inputs), **kw})
    def fake_bake(self, _cmd, spec, out_dir, fail_on=None):
        pin, tgts, br = spec["pin"] or PIN_A, bake.select(spec["faction"], spec["ships"]), spec.get("bake_res")
        done, blocked, pins = bake.plan(out_dir, pin, tgts, self.inputs, br, spec["purpose"])
        bake.write_run(out_dir, pin, tgts, done, pins, blocked, br, spec["purpose"])
        for n, c in ((n, c) for n, c in tgts.items() if n not in done):
            if fail_on and n == fail_on: raise RuntimeError(f"boom on {n}")
            f, r = bake_test.Tests.fake_build(None, n, c, self.inputs, q.Path(self.enterContext(tempfile.TemporaryDirectory())))
            done[n], pins[n] = bake.save_result(out_dir, n, c, pin, "L4", f, r), r
            self.baked.append((spec["job_id"], n))
            bake.write_run(out_dir, pin, tgts, done, pins, blocked, br, spec["purpose"])
    def test_queue_loop_fault_injection_resume_and_resilience(self):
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
        dd = self._put(disc := self.root / "disc", "disc_j", f"{S1},{S2}", "")
        self._put(disc, "fin_old", S1, PIN_A, "final")
        c_old = {**q._mk_claim("disc_j", "dead", "L4", 60, PIN_A, bake.read(dd["pending"] / "disc_j.json")), "heartbeat_utc": "2020-01-01T00:00:00Z"}
        q.replace_json(dd["active"] / "disc_j.claim.json", c_old)
        with contextlib.suppress(RuntimeError): self.fake_bake([], c_old["spec"] | {"pin": PIN_A}, disc / q.BAKES_DIR / c_old["attempt_dir"], fail_on=S2)
        self.baked.clear()
        r_new = self._run(disc, pin=PIN_B, worker_id="t-new")
        self.assertEqual((r_new["done"], r_new["failed"], sorted(r_new["skipped"])), ([], [], ["disc_j", "fin_old"]))
        self.assertEqual(sorted(self._run(disc, worker_id="t-old")["done"]), ["disc_j", "fin_old"])
        self.assertEqual(([n for j, n in self.baked if j == "disc_j"], list((disc / q.BAKES_DIR).glob("disc_j.*.tmp"))), ([S2], []))
        pf = self._put(pfd := self.root / "pf", "pf_j", f"{S1},{S2}", PIN_A)
        rp = self._run(pfd, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, fail_on=S2))
        self.assertEqual((rp["failed"], bake.read(pf["failed"] / "pf_j.json")["partial_ships"]), (["pf_j"], [S1]))
        bake.verify(pfd / q.BAKES_DIR / "pf_j", PIN_A, {S1: C1, S2: C2}, self.inputs, partial=True)
        kd, po_k = self._put(kill_drv := self.root / "kill", "kill_j"), kill_drv / q.BAKES_DIR / "kill_j"
        q.replace_json(po_k / "keep.json", {"owner": "succ"})
        cp_k, lk_k = kd["active"] / "kill_j.claim.json", kd["active"] / "kill_j.takeover.lock"
        err_r, err_l, orig_r, orig_c, orig_rep, t0 = iter((0, 1)), iter((0, 1)), bake.read, q.create_exclusive_json, q.replace_json, time.monotonic()
        def flaky_r(p):
            if p == cp_k and next(err_r, 0): raise OSError("Drive read")
            return orig_r(p)
        def flaky_c(p, d):
            if p == lk_k and next(err_l, 0): raise OSError("Drive lock")
            return orig_c(p, d)
        def track_rep(p, d):
            orig_rep(p, d)
            if p == cp_k and d.get("worker_id") == "w-lost": orig_rep(cp_k, q._mk_claim("kill_j", "succ", "L4", 600, PIN_A, None))
        with patch.object(bake, "read", side_effect=flaky_r), patch.object(q, "create_exclusive_json", side_effect=flaky_c), \
             patch.object(q, "replace_json", side_effect=track_rep), \
             patch.object(q, "_runner_cmd", return_value=[sys.executable, "-c", "import time; time.sleep(30)"]):
            r_k = q.run_loop(kill_drv, pin=PIN_A, lease_sec=0.3, worker_id="w-lost", inputs_dir=self.inputs)
        self.assertTrue("HEARTBEAT WARN kill_j" in self.out.getvalue() and time.monotonic() - t0 < 5.0 and not r_k["done"])
        self.assertEqual((bake.read(po_k / "keep.json")["owner"], bake.read(cp_k)["worker_id"], list(po_k.parent.glob("*.tmp"))), ("succ", "succ", []))
        ed = self._put(edrv := self.root / "err", "p_err")
        def fail_pend(p):
            if p == ed["pending"] / "p_err.json": raise OSError("persistent Drive read error")
            return orig_r(p)
        with patch.object(bake, "read", side_effect=fail_pend): re_p = self._run(edrv)
        self.assertTrue(not re_p["failed"] and (ed["pending"] / "p_err.json").is_file() and not any(ed["failed"].iterdir()))
        fd = self._put(fdrv := self.root / "fin_err", "fin_e")
        self.baked.clear()
        orig_cs = q.claim_state
        def fail_fin(d, jid, cp, wid, nonce, retries=1):
            if retries > 1 and any((fdrv / q.BAKES_DIR).glob("fin_e.attempt-*.tmp")): return "unknown"
            return orig_cs(d, jid, cp, wid, nonce, retries)
        with patch.object(q, "claim_state", side_effect=fail_fin): rf_e = self._run(fdrv, worker_id="w-fin")
        self.assertTrue(not rf_e["done"] and not rf_e["failed"] and any((fdrv / q.BAKES_DIR).glob("fin_e.attempt-*.tmp")))
        q.replace_json(fd["active"] / "fin_e.claim.json", {**bake.read(fd["active"] / "fin_e.claim.json"), "heartbeat_utc": "2020-01-01T00:00:00Z"})
        self.assertEqual((self._run(fdrv, lease_sec=60, worker_id="w-res")["done"], len(self.baked)), (["fin_e"], 1))
        bake.verify(fdrv / q.BAKES_DIR / "fin_e", PIN_A, {S1: C1}, self.inputs)
        def run_fault(drv, fail_at):
            cnt = [0]
            def wrap(fn):
                def inner(*a, **kw):
                    if a and str(drv) in str(a[0]):
                        cnt[0] += 1
                        if cnt[0] == fail_at: raise OSError(f"fault #{fail_at}")
                    return fn(*a, **kw)
                return inner
            hooks = ((bake, "read", {}), (bake, "atomic_json", {}), (bake, "publish", {}), (os, "open", {}), (q.Path, "unlink", dict(autospec=True)))
            with contextlib.ExitStack() as es:
                for obj, attr, kw in hooks: es.enter_context(patch.object(obj, attr, side_effect=wrap(getattr(obj, attr)), **kw))
                try: res = self._run(drv, worker_id="w1")
                except OSError: res = dict(done=[], failed=[])
            return cnt[0], res
        self._put(base_f := self.root / "fi0", "fi_j")
        total_calls, base_r = run_fault(base_f, 0)
        self.assertTrue(total_calls >= 10 and base_r["done"] == ["fi_j"])
        for k in range(1, total_calls + 1):
            self._put(dk := self.root / f"fi_{k}", "fi_j")
            self.baked.clear()
            _, r1 = run_fault(dk, k)
            self.assertEqual(list((dk / q.QUEUE_DIR / "failed").iterdir()), [], f"fault #{k} failed good job")
            if not r1["done"]: self.assertEqual(self._run(dk, lease_sec=60, worker_id="w2")["done"], ["fi_j"], f"fault #{k} rescue")
            self.assertEqual(len(self.baked), 1, f"fault #{k} rebaked/deleted verified ship")
            bake.verify(dk / q.BAKES_DIR / "fi_j", PIN_A, {S1: C1}, self.inputs)
        for jid, shp in (("c1_fail", S1), ("c2_big", f"{S1},{S2}"), ("c3_ok", S1)): cd = self._put(cap_drv := self.root / "cap", jid, shp)
        for nm in ("c3_ok.claim.json", "c3_ok.takeover.lock"):
            (p := cd["active"] / nm).touch()
            os.utime(p, (1000000, 1000000))
        rc = self._run(cap_drv, max_ships=1, lease_sec=60, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, fail_on=S1 if s["job_id"] == "c1_fail" else None))
        self.assertEqual((rc["failed"], rc["done"], rc["ships"], list(rc["skipped"])), (["c1_fail"], ["c3_ok"], 1, ["c2_big"]))
        self.assertTrue((cd["pending"] / "c2_big.json").is_file() and not any(cd["active"].iterdir()))
        (q.queue_dirs(bd := self.root / "bad")["pending"] / "bad_j.json").write_text("{corrupt", encoding="utf-8")
        self.assertNotEqual(subprocess.run(bake.python(q.__file__, "--run", "--drive-root", bd, "--pin", PIN_A), capture_output=True).returncode, 0)
if __name__ == "__main__": unittest.main(verbosity=2)
