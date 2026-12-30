"""CPU-only offline tests for the Colab Drive Queue Loop (Issue #5107)."""
import concurrent.futures
import contextlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
if str(HERE := Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(HERE))
import colab_bake_runner as bake  # noqa: E402
import colab_bake_selftest as bake_test  # noqa: E402
import colab_queue as q  # noqa: E402

PIN_A = "a" * 40
PIN_B = "b" * 40
S1, C1 = "voidsworn_S10", "V16_37"
S2, C2 = "voidsworn_S11", "V15_37"
S3, C3 = "voidsworn_S8", "V1b_r_23"


class QueueTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.out = io.StringIO()
        self.baked = []
        self.enterContext(contextlib.redirect_stdout(self.out))

    def _drive(self, name):
        """Create an isolated temp Drive mount with voidsworn_inputs inside the same mount."""
        drv = self.root / name
        inputs = drv / q.INPUTS_DIR
        inputs.mkdir(parents=True, exist_ok=True)
        for ship in (S1, S2, S3):
            (inputs / f"{ship}_b0.npz").write_bytes(f"ref-{ship}".encode())
        return drv, inputs

    def _put(self, drv, jid, ships=S1, pin=PIN_A, purpose="review", strict=True, bake_res=None, faction="voidsworn"):
        dirs = q.queue_dirs(drv)
        spec = dict(job_id=jid, faction=faction, ships=ships, purpose=purpose, strict=strict, pin=pin)
        if bake_res is not None:
            spec["bake_res"] = bake_res
        q.replace_json(dirs["pending"] / f"{jid}.json", spec)
        return dirs

    def _run(self, drv, inputs=None, **kw):
        inp = inputs or (drv / q.INPUTS_DIR)
        pin = kw.get("pin", PIN_A)
        runner = kw.pop("runner_fn", lambda cmd, spec, out_dir: self.fake_bake(cmd, spec, out_dir, inp))
        with patch.object(bake, "git", return_value=pin):
            return q.run_loop(drv, **{**dict(pin=pin, runner_fn=runner, inputs_dir=inp), **kw})

    def fake_bake(self, _cmd, spec, out_dir, inputs, fail_on=None, after_ship=None):
        pin = spec["pin"] or PIN_A
        targets = bake.select(spec["faction"], spec["ships"])
        bake_res = spec.get("bake_res")
        done, blocked, pins = bake.plan(out_dir, pin, targets, inputs, bake_res, spec["purpose"])
        if spec.get("strict") and blocked:
            raise ValueError(f"Blocked targets: {', '.join(blocked)}. Restore inputs before baking.")
        bake.write_run(out_dir, pin, targets, done, pins, blocked, bake_res, spec["purpose"])
        for name, code in targets.items():
            if name in done or name in blocked:
                continue
            if fail_on and name == fail_on:
                raise RuntimeError(f"boom on {name}")
            scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
            files, refs = bake_test.Tests.fake_build(None, name, code, inputs, scratch)
            # Match real Colab ships, which routinely include 0-byte log_guard.txt and log_trace.txt.
            for empty_log in ("log_guard.txt", "log_trace.txt"):
                lp = scratch / empty_log
                lp.write_bytes(b"")
                files.append(lp)
            bake.check_match(name, pins[name], refs)
            done[name] = bake.save_result(out_dir, name, code, pin, "L4", files, refs)
            self.baked.append((spec["job_id"], name))
            bake.write_run(out_dir, pin, targets, done, pins, blocked, bake_res, spec["purpose"])
            if after_ship:
                after_ship(name, out_dir)
        bake.require(not blocked, f"Incomplete bake: {len(done)}/{len(targets)} complete")

    def test_preview_security_pause_race_and_sharded_views(self):
        p0, _ = self._drive("d0")
        d0 = self._put(p0, "prev_1")
        self.assertEqual(self._run(p0, dry_run=True)["done"], [])
        self.assertIn("PREVIEW READY prev_1", self.out.getvalue())
        self.assertEqual(list(d0["active"].iterdir()), [])
        for bad in ("../evil", "a/b", "bad.id"):
            self.assertRaises(ValueError, q.validate_spec, dict(job_id=bad, faction="voidsworn", ships=S1))
        with patch.object(Path, "is_symlink", autospec=True, side_effect=lambda p: p.stem == "prev_1"):
            self.assertIsNone(q.claim_next(p0, "s", PIN_A))

        def on_lock(d, jid, wid, ls, *a, _orig=q._job_lock, **kw):
            if wid == "B":
                self.assertEqual(self._run(p0, worker_id="A")["done"], ["prev_1"])
            return _orig(d, jid, wid, ls, *a, **kw)

        with patch.object(q, "_job_lock", side_effect=on_lock):
            self.assertIsNone(q.claim_next(p0, "B", PIN_A))

        v1, inp1 = self._drive("v1")
        v2, inp2 = self._drive("v2")
        ids = [f"sh_{c}" for c in "abcdef"]
        for v in (v1, v2):
            for jid in ids:
                self._put(v, jid)
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            futs = [pool.submit(self._run, v, max_ships=10, tab_index=i, tab_count=2) for i, v in ((1, v1), (2, v2))]
            r1, r2 = [f.result() for f in futs]
        self.assertTrue(set(r1["done"]).isdisjoint(r2["done"]))
        self.assertEqual(set(r1["done"]) | set(r2["done"]), set(ids))
        for drv, inp, res in ((v1, inp1, r1), (v2, inp2, r2)):
            for jid in res["done"]:
                bake.verify(drv / q.BAKES_DIR / jid, PIN_A, {S1: C1}, inp)

    def test_per_ship_preservation_disconnect_damage_and_changed_reference(self):
        # (a) Disconnect with ship 2 half-uploaded: rescue on PIN_A bakes ONLY ship 2; PIN_B skips untouched.
        disc, inp_d = self._drive("disc")
        dd = self._put(disc, "disc_j", f"{S1},{S2}", "")
        self._put(disc, "fin_old", S1, PIN_A, "final")
        c_old = {
            **q._mk_claim("disc_j", "dead", "L4", 60, PIN_A, bake.read(dd["pending"] / "disc_j.json")),
            "heartbeat_utc": "2020-01-01T00:00:00Z",
        }
        q.replace_json(dd["active"] / "disc_j.claim.json", c_old)
        old_attempt = disc / q.BAKES_DIR / c_old["attempt_dir"]
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], c_old["spec"] | {"pin": PIN_A}, old_attempt, inp_d, fail_on=S2)
        half_s2 = old_attempt / S2
        half_s2.mkdir(parents=True, exist_ok=True)
        (half_s2 / ".done.json").write_text("{truncated", encoding="utf-8")
        (half_s2 / f"{C2}.glb").write_bytes(b"half")
        self.baked.clear()
        r_new = self._run(disc, pin=PIN_B, worker_id="t-new")
        self.assertEqual((r_new["done"], r_new["failed"], sorted(r_new["skipped"])), ([], [], ["disc_j", "fin_old"]))
        self.assertEqual(sorted(self._run(disc, worker_id="t-old")["done"]), ["disc_j", "fin_old"])
        self.assertEqual([n for j, n in self.baked if j == "disc_j"], [S2])
        self.assertEqual(list((disc / q.BAKES_DIR).glob("disc_j.*.tmp")), [])
        bake.verify(disc / q.BAKES_DIR / "disc_j", PIN_A, {S1: C1, S2: C2}, inp_d)

        # (b) Damaged ship 2 of 3 before final verify: good ships 1 and 3 are preserved in out_dir.
        dmg, inp_g = self._drive("dmg")
        gd = self._put(dmg, "dmg_j", f"{S1},{S2},{S3}", PIN_A)

        def damage_s2(name, out_dir):
            if name == S3:
                (out_dir / S2 / f"{C2}.glb").write_bytes(b"corrupted")

        rg = self._run(dmg, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp_g, after_ship=damage_s2))
        self.assertEqual(rg["failed"], ["dmg_j"])
        self.assertEqual(bake.read(gd["failed"] / "dmg_j.json")["partial_ships"], [S1, S3])
        # Opus R9 #2: attempt folder with unsaved S2/.done.json is retained until S2 is verified in out_dir.
        self.assertEqual(len(list((dmg / q.BAKES_DIR).glob("dmg_j.*.tmp"))), 1)
        bake.checkpoint(dmg / q.BAKES_DIR / "dmg_j", S1, C1, PIN_A)
        bake.checkpoint(dmg / q.BAKES_DIR / "dmg_j", S3, C3, PIN_A)
        bake.verify(dmg / q.BAKES_DIR / "dmg_j", PIN_A, {S1: C1, S2: C2, S3: C3}, inp_g, partial=True)
        # Re-queuing repairs S2 into out_dir and cleans up the retained attempt folder once all ships are saved.
        (gd["failed"] / "dmg_j.json").unlink()
        self._put(dmg, "dmg_j", f"{S1},{S2},{S3}", PIN_A)
        self.assertEqual(self._run(dmg, worker_id="w-dmg-fix")["done"], ["dmg_j"])
        self.assertEqual(list((dmg / q.BAKES_DIR).glob("dmg_j.*.tmp")), [])
        bake.verify(dmg / q.BAKES_DIR / "dmg_j", PIN_A, {S1: C1, S2: C2, S3: C3}, inp_g)

        # (c) Reference changed for ship 3 after ships 1 and 2 finished: good ships 1 and 2 are preserved.
        chg, inp_c = self._drive("chg")
        cd = self._put(chg, "chg_j", f"{S1},{S2},{S3}", PIN_A)

        def mutate_s3_ref(name, _out_dir):
            if name == S2:
                (inp_c / f"{S3}_b0.npz").write_bytes(b"changed-reference-bytes")

        rc = self._run(chg, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp_c, after_ship=mutate_s3_ref))
        self.assertEqual(rc["failed"], ["chg_j"])
        self.assertEqual(bake.read(cd["failed"] / "chg_j.json")["partial_ships"], [S1, S2])
        self.assertEqual(list((chg / q.BAKES_DIR).glob("chg_j.*.tmp")), [])
        bake.checkpoint(chg / q.BAKES_DIR / "chg_j", S1, C1, PIN_A)
        bake.checkpoint(chg / q.BAKES_DIR / "chg_j", S2, C2, PIN_A)
        bake.verify(chg / q.BAKES_DIR / "chg_j", PIN_A, {S1: C1, S2: C2, S3: C3}, None, partial=True)

    def test_requeue_failed_job_with_new_commit_pin(self):
        drv, inp = self._drive("requeue")
        dirs = self._put(drv, "rq_j", f"{S1},{S2}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "rq_j.json")["partial_ships"]), (["rq_j"], [S1]))
        bake.checkpoint(drv / q.BAKES_DIR / "rq_j", S1, C1, PIN_A)
        # Remove failed receipt and re-queue the same job ID pinned to a new commit PIN_B.
        (dirs["failed"] / "rq_j.json").unlink()
        self._put(drv, "rq_j", f"{S1},{S2}", PIN_B)
        self.baked.clear()
        r_old = self._run(drv, pin=PIN_A, worker_id="tab-old")
        self.assertEqual((r_old["done"], list(r_old["skipped"])), ([], ["rq_j"]))
        r_new = self._run(drv, pin=PIN_B, worker_id="tab-new")
        self.assertEqual((r_new["done"], r_new["failed"]), (["rq_j"], []))
        self.assertEqual([n for j, n in self.baked if j == "rq_j"], [S1, S2])
        bake.verify(drv / q.BAKES_DIR / "rq_j", PIN_B, {S1: C1, S2: C2}, inp)

    def test_heartbeat_claim_not_found_and_takeover_kill(self):
        kill_drv, inp_k = self._drive("kill")
        kd = self._put(kill_drv, "kill_j")
        po_k = kill_drv / q.BAKES_DIR / "kill_j"
        q.replace_json(po_k / "keep.json", {"owner": "succ"})
        cp_k = kd["active"] / "kill_j.claim.json"
        lk_k = kd["active"] / "kill_j.takeover.lock"
        # Beat 1: lock OSError + claim FileNotFoundError; Beat 2: claim OSError; Beat 3: renew -> successor swap; Beat 4: kill.
        read_faults = iter((None, FileNotFoundError("blip"), OSError("Drive read")))
        lock_faults = iter((None, OSError("Drive lock")))
        orig_r, orig_c, orig_rep = bake.read, q.create_exclusive_json, q.replace_json
        renewed = []

        def flaky_r(path):
            if path == cp_k and (exc := next(read_faults, None)) is not None:
                raise exc
            return orig_r(path)

        def flaky_c(path, data):
            if path == lk_k and (exc := next(lock_faults, None)) is not None:
                raise exc
            return orig_c(path, data)

        def track_rep(path, data, *a, **kw):
            orig_rep(path, data, *a, **kw)
            if path.name.startswith("kill_j.hb.") and data.get("worker_id") == "w-lost" and not renewed:
                renewed.append(1)
                orig_rep(cp_k, q._mk_claim("kill_j", "succ", "L4", 600, PIN_A, None))

        t0 = time.monotonic()
        with patch.object(bake, "git", return_value=PIN_A), \
             patch.object(bake, "read", side_effect=flaky_r), \
             patch.object(q, "create_exclusive_json", side_effect=flaky_c), \
             patch.object(q, "replace_json", side_effect=track_rep), \
             patch.object(q, "_runner_cmd", return_value=[sys.executable, "-c", "import time; time.sleep(30)"]):
            r_k = q.run_loop(kill_drv, pin=PIN_A, lease_sec=1.0, worker_id="w-lost", inputs_dir=inp_k)
        self.assertTrue(renewed)
        self.assertIn("HEARTBEAT WARN kill_j", self.out.getvalue())
        self.assertLess(time.monotonic() - t0, 5.0)
        self.assertEqual(r_k["done"], [])
        self.assertEqual(bake.read(po_k / "keep.json")["owner"], "succ")
        self.assertEqual(bake.read(cp_k)["worker_id"], "succ")
        self.assertEqual(len(list(po_k.parent.glob("kill_j.attempt-*.tmp"))), 1)

        # Claim FileNotFoundError at finalize: single blip retries & succeeds; persistent preserves finished attempt.
        fnf_drv, inp_f = self._drive("fnf_fin")
        fd = self._put(fnf_drv, "fnf_j")
        cp_f = fd["active"] / "fnf_j.claim.json"
        self.baked.clear()

        def persist_fnf(path):
            if path == cp_f and any((fnf_drv / q.BAKES_DIR).glob("fnf_j.attempt-*.tmp")):
                raise FileNotFoundError("Drive FUSE ENOENT")
            return orig_r(path)

        with patch.object(bake, "read", side_effect=persist_fnf):
            rf = self._run(fnf_drv, worker_id="w-fnf")
        self.assertEqual((rf["done"], rf["failed"]), ([], []))
        self.assertTrue(any((fnf_drv / q.BAKES_DIR).glob("fnf_j.attempt-*.tmp")))
        q.replace_json(cp_f, {**bake.read(cp_f), "heartbeat_utc": "2020-01-01T00:00:00Z"})
        self.assertEqual((self._run(fnf_drv, lease_sec=60, worker_id="w-res")["done"], len(self.baked)), (["fnf_j"], 1))
        bake.verify(fnf_drv / q.BAKES_DIR / "fnf_j", PIN_A, {S1: C1}, inp_f)

    def test_reference_io_errors_and_single_drive_call_fault_injection(self):
        # Reference-file OSError once and twice in a row at final verify -> retries and completes cleanly.
        orig_digest, orig_read = bake.digest, bake.read
        for fail_count in (1, 2):
            drv, inp = self._drive(f"ref_{fail_count}")
            self._put(drv, "ref_j", f"{S1},{S2}", PIN_A)
            self.baked.clear()
            rem = [fail_count]

            def flaky_ref_digest(path):
                if path.parent == inp and rem[0] > 0 and any((drv / q.BAKES_DIR).glob("ref_j.attempt-*.tmp")):
                    # Fail only after both ships finished (during final verify).
                    if any((p / S2 / ".done.json").is_file() for p in (drv / q.BAKES_DIR).glob("ref_j.attempt-*.tmp")):
                        rem[0] -= 1
                        raise OSError("Drive reference read error")
                return orig_digest(path)

            with patch.object(bake, "digest", side_effect=flaky_ref_digest):
                rr = self._run(drv, worker_id="w-ref")
            self.assertEqual((rr["done"], rr["failed"], len(self.baked)), (["ref_j"], [], 2))
            bake.verify(drv / q.BAKES_DIR / "ref_j", PIN_A, {S1: C1, S2: C2}, inp)

        # Persistent reference OSError at final verify -> never fails job and preserves both finished ships for rescue.
        pdrv, pinp = self._drive("ref_persist")
        self._put(pdrv, "ref_p", f"{S1},{S2}", PIN_A)
        self.baked.clear()

        def persist_ref_digest(path):
            if path.parent == pinp and any((p / S2 / ".done.json").is_file() for p in (pdrv / q.BAKES_DIR).glob("ref_p.attempt-*.tmp")):
                raise OSError("persistent Drive reference error")
            return orig_digest(path)

        with patch.object(bake, "digest", side_effect=persist_ref_digest):
            rp = self._run(pdrv, worker_id="w-p1")
        self.assertEqual((rp["done"], rp["failed"]), ([], []))
        self.assertEqual(self._run(pdrv, lease_sec=60, worker_id="w-p2")["done"], ["ref_p"])
        self.assertEqual(len(self.baked), 2)
        bake.verify(pdrv / q.BAKES_DIR / "ref_p", PIN_A, {S1: C1, S2: C2}, pinp)

        # Subprocess Drive EIO (real Colab _run_child path) defers safely without failing the job.
        sdrv, sinp = self._drive("sub_eio")
        self._put(sdrv, "sub_j")
        eio_cmd = [sys.executable, "-c", "import sys; print('FAIL [Errno 5] Input/output error'); sys.exit(1)"]
        with patch.object(bake, "git", return_value=PIN_A), patch.object(q, "_runner_cmd", return_value=eio_cmd):
            rs = q.run_loop(sdrv, pin=PIN_A, worker_id="w-eio", inputs_dir=sinp)
        self.assertEqual((rs["done"], rs["failed"]), ([], []))
        self.assertEqual(list((sdrv / q.QUEUE_DIR / "failed").iterdir()), [])

        # Persistent pending-spec read OSError never fails or erases pending/<job_id>.json.
        edrv, _ = self._drive("pend_err")
        ed = self._put(edrv, "p_err")

        def fail_pend(path):
            if path == ed["pending"] / "p_err.json":
                raise OSError("persistent pending read error")
            return orig_read(path)

        with patch.object(bake, "read", side_effect=fail_pend):
            re_p = self._run(edrv)
        self.assertEqual(re_p["failed"], [])
        self.assertTrue((ed["pending"] / "p_err.json").is_file())
        self.assertEqual(list(ed["failed"].iterdir()), [])

        # Single-Drive-call fault-injection loop with voidsworn_inputs INSIDE the fault-injected Drive mount.
        def run_fault(drv, fail_at):
            cnt = [0]

            def wrap(fn):
                def inner(*a, **kw):
                    if a and str(drv) in str(a[0]):
                        cnt[0] += 1
                        if cnt[0] == fail_at:
                            raise OSError(f"fault #{fail_at}")
                    return fn(*a, **kw)
                return inner

            hooks = (
                (bake, "read", {}),
                (bake, "digest", {}),
                (bake, "atomic_json", {}),
                (bake, "publish", {}),
                (os, "open", {}),
                (Path, "unlink", dict(autospec=True)),
            )
            with contextlib.ExitStack() as es:
                for obj, attr, kw in hooks:
                    es.enter_context(patch.object(obj, attr, side_effect=wrap(getattr(obj, attr)), **kw))
                try:
                    res = self._run(drv, worker_id="w1")
                except OSError:
                    res = dict(done=[], failed=[])
            return cnt[0], res

        base_f, _ = self._drive("fi0")
        self._put(base_f, "fi_j")
        total_calls, base_r = run_fault(base_f, 0)
        self.assertGreaterEqual(total_calls, 15)
        self.assertEqual(base_r["done"], ["fi_j"])
        for k in range(1, total_calls + 1):
            dk, inpk = self._drive(f"fi_{k}")
            self._put(dk, "fi_j")
            self.baked.clear()
            _, r1 = run_fault(dk, k)
            self.assertEqual(list((dk / q.QUEUE_DIR / "failed").iterdir()), [], f"fault #{k} failed good job")
            if not r1["done"]:
                self.assertEqual(self._run(dk, lease_sec=60, worker_id="w2")["done"], ["fi_j"], f"fault #{k} rescue")
            self.assertEqual(len(self.baked), 1, f"fault #{k} rebaked/deleted verified ship")
            bake.verify(dk / q.BAKES_DIR / "fi_j", PIN_A, {S1: C1}, inpk)

    def test_crash_recovery_ship_cap_status_and_cli_exit(self):
        cap_drv, inp_c = self._drive("cap")
        for jid, shp in (("c1_fail", S1), ("c2_big", f"{S1},{S2}"), ("c3_ok", S1)):
            cd = self._put(cap_drv, jid, shp)
        for nm in ("c3_ok.claim.json", "c3_ok.takeover.lock"):
            p = cd["active"] / nm
            p.touch()
            os.utime(p, (1000000, 1000000))
        rc = self._run(
            cap_drv,
            max_ships=1,
            lease_sec=60,
            runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp_c, fail_on=S1 if s["job_id"] == "c1_fail" else None),
        )
        self.assertEqual((rc["failed"], rc["done"], rc["ships"], list(rc["skipped"])), (["c1_fail"], ["c3_ok"], 1, ["c2_big"]))
        self.assertTrue((cd["pending"] / "c2_big.json").is_file() and not any(cd["active"].iterdir()))
        # Post-done leftover claim/pending files are excluded from queue_status counts.
        q.replace_json(cd["active"] / "c3_ok.claim.json", q._mk_claim("c3_ok", "dead", "L4", 60, PIN_A, None))
        st = q.queue_status(cap_drv)
        self.assertEqual((st["pending"], st["active"], st["done"], st["failed"]), (["c2_big"], [], ["c3_ok"], ["c1_fail"]))

        bd, _ = self._drive("bad")
        (q.queue_dirs(bd)["pending"] / "bad_j.json").write_text("{corrupt", encoding="utf-8")
        real_head = bake.git("rev-parse", "HEAD")
        proc = subprocess.run(bake.python(q.__file__, "--run", "--drive-root", bd, "--pin", real_head), capture_output=True)
        self.assertNotEqual(proc.returncode, 0)
        self.assertTrue((q.queue_dirs(bd)["failed"] / "bad_j.json").is_file())

    def test_subset_requeue_skipped_preserves_saved_ships(self):
        drv, inp = self._drive("subset")
        dirs = self._put(drv, "sub_j", f"{S1},{S2},{S3}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S3))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "sub_j.json")["partial_ships"]), (["sub_j"], [S1, S2]))
        out_dir = drv / q.BAKES_DIR / "sub_j"
        # Remove failed receipt and re-queue ONLY ship 3 at the same pin: must skip and keep ships 1 and 2 intact.
        (dirs["failed"] / "sub_j.json").unlink()
        self._put(drv, "sub_j", S3, PIN_A)
        self.baked.clear()
        self._run(drv, dry_run=True)
        self.assertIn("PREVIEW SKIP sub_j", self.out.getvalue())
        r_sub = self._run(drv, worker_id="w-sub")
        self.assertEqual((r_sub["done"], r_sub["failed"], list(r_sub["skipped"])), ([], [], ["sub_j"]))
        self.assertIn("new job_id", r_sub["skipped"]["sub_j"])
        self.assertTrue((dirs["pending"] / "sub_j.json").is_file())
        self.assertEqual(list(dirs["active"].iterdir()), [])
        self.assertEqual(self.baked, [])
        bake.checkpoint(out_dir, S1, C1, PIN_A)
        bake.checkpoint(out_dir, S2, C2, PIN_A)
        bake.verify(out_dir, PIN_A, {S1: C1, S2: C2, S3: C3}, inp, partial=True)
        # Re-queuing all 3 ships at PIN_A reuses ships 1 and 2 and bakes ONLY ship 3.
        self._put(drv, "sub_j", f"{S1},{S2},{S3}", PIN_A)
        r_full = self._run(drv, worker_id="w-full")
        self.assertEqual((r_full["done"], r_full["failed"]), (["sub_j"], []))
        self.assertEqual([n for j, n in self.baked if j == "sub_j"], [S3])
        bake.verify(out_dir, PIN_A, {S1: C1, S2: C2, S3: C3}, inp)
        # Re-queuing a narrower subset at a NEW commit PIN_B still runs fresh at PIN_B.
        (dirs["done"] / "sub_j.json").unlink()
        self._put(drv, "sub_j", S3, PIN_B)
        self.baked.clear()
        r_new = self._run(drv, pin=PIN_B, worker_id="w-pinb")
        self.assertEqual((r_new["done"], r_new["failed"], [n for j, n in self.baked if j == "sub_j"]), (["sub_j"], [], [S3]))
        bake.verify(out_dir, PIN_B, {S3: C3}, inp)

    def test_lost_lease_preserves_attempt_for_successor_and_vanished_copy_rebakes(self):
        # (a) Tab A finishes ship 1, loses lease to Tab B, and leaves its attempt_dir intact for Tab B to copy.
        drv, inp = self._drive("lost_copy")
        dirs = self._put(drv, "ll_j", f"{S1},{S2}", PIN_A)
        cp = dirs["active"] / "ll_j.claim.json"
        bakes_root = drv / q.BAKES_DIR
        a_attempt = []
        s1_ready, takeover_done = threading.Event(), threading.Event()

        def tab_a_runner(cmd, spec, out_dir):
            a_attempt.append(out_dir)
            def after_s1(name, _od):
                if name == S1:
                    s1_ready.set()
                    takeover_done.wait(5.0)
                    raise RuntimeError("stopped after lease loss")
            self.fake_bake(cmd, spec, out_dir, inp, after_ship=after_s1)

        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            fut_a = pool.submit(self._run, drv, worker_id="w-a", lease_sec=60, runner_fn=tab_a_runner)
            self.assertTrue(s1_ready.wait(5.0))
            # Expire Tab A's claim and swap ownership to Tab B before letting Tab A hit lost-lease exit.
            q.replace_json(cp, {**bake.read(cp), "heartbeat_utc": "2020-01-01T00:00:00Z"})
            claimed_b = q.claim_next(drv, "w-b", PIN_A, lease_sec=60)
            self.assertIsNotNone(claimed_b)
            takeover_done.set()
            r_a = fut_a.result()
        self.assertEqual((r_a["done"], r_a["failed"]), ([], []))
        self.assertEqual(len(a_attempt), 1)
        self.assertTrue(a_attempt[0].is_dir())
        bake.checkpoint(a_attempt[0], S1, C1, PIN_A)
        # Tab B now runs (via stale-claim handoff to clean run_loop) and copies S1 from Tab A's attempt without rebaking S1.
        q.replace_json(cp, {**bake.read(cp), "heartbeat_utc": "2020-01-01T00:00:00Z"})
        self.baked.clear()
        r_b = self._run(drv, worker_id="w-b2", lease_sec=60)
        self.assertEqual((r_b["done"], r_b["failed"]), (["ll_j"], []))
        self.assertEqual([n for j, n in self.baked if j == "ll_j"], [S2])
        self.assertEqual(list(bakes_root.glob("ll_j.*.tmp")), [])
        bake.verify(bakes_root / "ll_j", PIN_A, {S1: C1, S2: C2}, inp)

        # (b) Source ship vanishes mid-copy: partial destination is cleaned and Tab B rebakes cleanly instead of failing.
        vdrv, vinp = self._drive("vanish")
        vdirs = self._put(vdrv, "van_j", f"{S1},{S2}", PIN_A)
        stale_attempt = vdrv / q.BAKES_DIR / "van_j.attempt-deadbeef.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(vdirs["pending"] / "van_j.json"), stale_attempt, vinp, fail_on=S2)
        orig_copyfile = shutil.copyfile
        vanished = []

        def vanish_mid_copy(src, dst, *a, **kw):
            res = orig_copyfile(src, dst, *a, **kw)
            if not vanished and str(stale_attempt) in str(src):
                vanished.append(1)
                shutil.rmtree(stale_attempt, ignore_errors=True)
            return res

        self.baked.clear()
        with patch.object(shutil, "copyfile", side_effect=vanish_mid_copy):
            r_v = self._run(vdrv, worker_id="w-van")
        self.assertTrue(vanished)
        self.assertEqual((r_v["done"], r_v["failed"]), (["van_j"], []))
        self.assertEqual([n for j, n in self.baked if j == "van_j"], [S1, S2])
        self.assertEqual(list((vdrv / q.BAKES_DIR).glob("van_j.*.tmp")), [])
        bake.verify(vdrv / q.BAKES_DIR / "van_j", PIN_A, {S1: C1, S2: C2}, vinp)

    def test_subset_guard_purpose_and_cleanup_fail_closed_on_enoent(self):
        # (a) Astra #1: Save S1, fail S2, requeue S2 alone at PIN_A with ENOENT on S1/.done.json check.
        drv, inp = self._drive("sub_enoent")
        dirs = self._put(drv, "se_j", f"{S1},{S2}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "se_j.json")["partial_ships"]), (["se_j"], [S1]))
        (dirs["failed"] / "se_j.json").unlink()
        self._put(drv, "se_j", S2, PIN_A)
        out_dir = drv / q.BAKES_DIR / "se_j"
        s1_marker = out_dir / S1 / ".done.json"
        orig_exists, orig_read = Path.exists, bake.read
        seen_read = [False]
        fired_once = [False]

        def track_read(path):
            val = orig_read(path)
            if path == s1_marker:
                seen_read[0] = True
            return val

        def enoent_exists(path):
            if path == s1_marker and seen_read[0] and not fired_once[0]:
                fired_once[0] = True
                return False
            return orig_exists(path)

        with patch.object(bake, "read", side_effect=track_read), \
             patch.object(Path, "exists", autospec=True, side_effect=enoent_exists):
            r_once = self._run(drv, worker_id="w-enoent-1")
        self.assertEqual((r_once["done"], r_once["failed"], list(r_once["skipped"])), ([], [], ["se_j"]))
        bake.checkpoint(out_dir, S1, C1, PIN_A)

        # Persistent ENOENT on discovered S1/.done.json during subset guard also fails closed (defers safely).
        def persist_enoent_read(path):
            if path == s1_marker:
                raise FileNotFoundError("persistent ENOENT on marker")
            return orig_read(path)

        with patch.object(bake, "read", side_effect=persist_enoent_read):
            r_pers = self._run(drv, worker_id="w-enoent-p")
        self.assertEqual((r_pers["done"], r_pers["failed"], list(r_pers["skipped"])), ([], [], ["se_j"]))
        bake.checkpoint(out_dir, S1, C1, PIN_A)

        # (b) Opus Follow-up #1: Changing purpose or bake_res under same job_id at same pin skips and keeps saved ships.
        self._put(drv, "se_j", f"{S1},{S2}", PIN_A, purpose="final")
        r_pur = self._run(drv, worker_id="w-pur")
        self.assertEqual((r_pur["done"], r_pur["failed"], list(r_pur["skipped"])), ([], [], ["se_j"]))
        self.assertIn("purpose=review", r_pur["skipped"]["se_j"])
        self._put(drv, "se_j", f"{S1},{S2}", PIN_A, purpose="review", strict=False, bake_res=1024)
        r_res = self._run(drv, worker_id="w-res")
        self.assertEqual((r_res["done"], r_res["failed"], list(r_res["skipped"])), ([], [], ["se_j"]))
        self.assertIn("bake_res=None", r_res["skipped"]["se_j"])
        bake.checkpoint(out_dir, S1, C1, PIN_A)

        # (c) Artoo R5: _safe_cleanup_attempts fails closed when a discovered marker raises persistent ENOENT.
        cdrv, cinp = self._drive("clean_fc")
        cdirs = self._put(cdrv, "cf_j", f"{S1},{S2}", PIN_A)
        att = cdrv / q.BAKES_DIR / "cf_j.attempt-12345678.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(cdirs["pending"] / "cf_j.json"), att, cinp, fail_on=S2)
        att_marker = att / S1 / ".done.json"
        empty_out = cdrv / q.BAKES_DIR / "cf_j"

        def fail_att_marker(path):
            if path == att_marker:
                raise FileNotFoundError(path)
            return orig_read(path)

        with patch.object(bake, "read", side_effect=fail_att_marker):
            q._safe_cleanup_attempts(cdrv / q.BAKES_DIR, "cf_j", empty_out, {S1: C1, S2: C2}, PIN_A)
        self.assertTrue(att.is_dir())
        bake.checkpoint(att, S1, C1, PIN_A)

    def test_publish_enoent_verifies_destination_before_done(self):
        # (a) One ENOENT on attempt_dir.exists() during publish still publishes and verifies destination before done/.
        drv1, inp1 = self._drive("pub_1")
        self._put(drv1, "p1_j", S1, PIN_A)
        orig_exists, orig_pub = Path.exists, bake.publish
        glitched = [False]

        def one_enoent(path):
            if ".attempt-" in path.name and not glitched[0] and (path / S1 / ".done.json").is_file():
                glitched[0] = True
                return False
            return orig_exists(path)

        with patch.object(Path, "exists", autospec=True, side_effect=one_enoent):
            r1 = self._run(drv1, worker_id="w-pub1")
        self.assertEqual((r1["done"], r1["failed"]), (["p1_j"], []))
        bake.verify(drv1 / q.BAKES_DIR / "p1_j", PIN_A, {S1: C1}, inp1)

        # (b) Persistent publish failure (destination never created) never writes done/ or unlinks pending/.
        drv2, inp2 = self._drive("pub_2")
        d2 = self._put(drv2, "p2_j", S1, PIN_A)
        self.baked.clear()

        def fail_pub(stage, dst):
            if dst == drv2 / q.BAKES_DIR / "p2_j":
                raise FileNotFoundError("Drive publish ENOENT")
            return orig_pub(stage, dst)

        with patch.object(bake, "publish", side_effect=fail_pub):
            r2 = self._run(drv2, worker_id="w-pub2")
        self.assertEqual((r2["done"], r2["failed"]), ([], []))
        self.assertFalse((d2["done"] / "p2_j.json").exists())
        self.assertTrue((d2["pending"] / "p2_j.json").is_file())
        self.assertTrue(any((drv2 / q.BAKES_DIR).glob("p2_j.attempt-*.tmp")))
        # Rescue finishes with 0 rebake once publish recovers.
        r2_res = self._run(drv2, worker_id="w-pub2-res")
        self.assertEqual((r2_res["done"], len(self.baked)), (["p2_j"], 1))
        bake.verify(drv2 / q.BAKES_DIR / "p2_j", PIN_A, {S1: C1}, inp2)

    def test_stale_owner_heartbeat_pause_cannot_overwrite_successor(self):
        # Astra #3: Tab A pauses 310s on 300s lease inside replace_json; Tab B takes over; A never overwrites B or steals lock.
        drv, _ = self._drive("hb_pause")
        dirs = self._put(drv, "hb_j", S1, PIN_A)
        now = [1_700_000_000.0]
        orig_rep = q.replace_json
        cp = dirs["active"] / "hb_j.claim.json"
        b_claim = []

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]):
            claimed_a = q.claim_next(drv, "tab-A", PIN_A, lease_sec=300)
            self.assertIsNotNone(claimed_a)
            jid, claim_a, _, _ = claimed_a
            hb_a = q._hb_path(dirs, jid, claim_a["nonce"])
            last_beat_a = [now[0], now[0]]
            lost_a = threading.Event()
            now[0] += 50.0

            def paused_replace(path, data, *a, **kw):
                if path == hb_a:
                    now[0] += 310.0
                    claimed_b = q.claim_next(drv, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(claimed_b)
                    b_claim.append(claimed_b[1])
                    self.assertEqual(q.claim_state(dirs, jid, cp, "tab-B", claimed_b[1]["nonce"]), "owned")
                return orig_rep(path, data, *a, **kw)

            with patch.object(q, "replace_json", side_effect=paused_replace):
                ok = q._beat_once(dirs, jid, cp, hb_a, claim_a, lost_a, [], last_beat_a)
            self.assertFalse(ok)
            self.assertTrue(lost_a.is_set())
            self.assertEqual(len(b_claim), 1)
            cur = bake.read(cp)
            self.assertEqual((cur["worker_id"], cur["nonce"]), ("tab-B", b_claim[0]["nonce"]))

            # Expired lock holder cannot release a successor's takeover lock on exit.
            lock = dirs["active"] / "lk_j.takeover.lock"
            with q._job_lock(dirs, "lk_j", "tab-A", 300) as held_a:
                self.assertTrue(held_a)
                now[0] += 310.0
                cm_b = q._job_lock(dirs, "lk_j", "tab-B", 300)
                held_b = cm_b.__enter__()
                self.assertTrue(held_b)
                b_lock = bake.read(lock)
            self.assertTrue(lock.is_file())
            self.assertEqual(bake.read(lock), b_lock)
            cm_b.__exit__(None, None, None)
            self.assertFalse(lock.exists())

    def test_partial_failure_charges_ship_cap(self):
        # Astra #4: With max_ships=2, Job A saves S1 then fails S2 -> Job B (2 ships) is skipped; Job C (1 ship) runs.
        drv, inp = self._drive("cap_partial")
        dirs = self._put(drv, "j1_part", f"{S1},{S2}", PIN_A)
        self._put(drv, "j2_two", f"{S2},{S3}", PIN_A)
        self._put(drv, "j3_one", S3, PIN_A)
        self.baked.clear()
        res = self._run(
            drv,
            max_ships=2,
            runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2 if s["job_id"] == "j1_part" else None),
        )
        self.assertEqual((res["failed"], res["done"], res["ships"]), (["j1_part"], ["j3_one"], 2))
        self.assertIn("j2_two", res["skipped"])
        self.assertEqual(len(self.baked), 2)
        self.assertTrue((dirs["pending"] / "j2_two.json").is_file())
        bake.checkpoint(drv / q.BAKES_DIR / "j1_part", S1, C1, PIN_A)
        bake.verify(drv / q.BAKES_DIR / "j3_one", PIN_A, {S3: C3}, inp)

    def test_pin_isolation_before_select_and_head_mismatch(self):
        # Astra #5a: Older tab on PIN_A skips a PIN_B job naming an unknown future ship without failing or deleting it.
        drv, inp = self._drive("pin_iso")
        dirs = self._put(drv, "e15_future", ships="eclipse_E15_future_unknown", pin=PIN_B, faction="eclipse")
        self._run(drv, pin=PIN_A, dry_run=True)
        self.assertIn("PREVIEW SKIP e15_future", self.out.getvalue())
        r_old = self._run(drv, pin=PIN_A, worker_id="tab-old")
        self.assertEqual((r_old["done"], r_old["failed"], list(r_old["skipped"])), ([], [], ["e15_future"]))
        self.assertTrue((dirs["pending"] / "e15_future.json").is_file())
        self.assertEqual(list(dirs["failed"].iterdir()), [])
        self.assertEqual(list(dirs["active"].iterdir()), [])

        # Astra #5b: Reject a tab --pin that differs from checkout HEAD before claiming any job.
        self._put(drv, "ok_j", S1, PIN_B)
        with patch.object(bake, "git", return_value=PIN_A):
            self.assertRaises(ValueError, q.run_loop, drv, pin=PIN_B, inputs_dir=inp)
        self.assertTrue((dirs["pending"] / "ok_j.json").is_file())
        self.assertEqual(list(dirs["active"].iterdir()), [])
        proc = subprocess.run(bake.python(q.__file__, "--run", "--drive-root", drv, "--pin", PIN_B), capture_output=True)
        self.assertNotEqual(proc.returncode, 0)
        self.assertTrue((dirs["pending"] / "ok_j.json").is_file())
        self.assertEqual(list(dirs["active"].iterdir()), [])

    def test_glb_stat_enoent_fails_closed_in_subset_guard_and_cleanup(self):
        # Astra #1: GLB stat ENOENT (is_file() -> False) turns into ValueError at colab_bake_runner.py:455.
        drv, inp = self._drive("glb_stat")
        dirs = self._put(drv, "glb_j", f"{S1},{S2}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "glb_j.json")["partial_ships"]), (["glb_j"], [S1]))
        (dirs["failed"] / "glb_j.json").unlink()
        self._put(drv, "glb_j", S2, PIN_A)
        out_dir = drv / q.BAKES_DIR / "glb_j"
        glb_path = out_dir / S1 / f"{C1}.glb"
        orig_is_file = Path.is_file
        for limit in (1, 100):
            hits = [0]

            def flaky_glb_is_file(path):
                if path == glb_path and hits[0] < limit:
                    hits[0] += 1
                    return False
                return orig_is_file(path)

            with patch.object(Path, "is_file", autospec=True, side_effect=flaky_glb_is_file):
                res = self._run(drv, worker_id=f"w-glb-{limit}")
            self.assertEqual((res["done"], res["failed"], list(res["skipped"])), ([], [], ["glb_j"]))
            bake.checkpoint(out_dir, S1, C1, PIN_A)

        # Same GLB stat ENOENT during _safe_cleanup_attempts must preserve the only verified attempt.
        cdrv, cinp = self._drive("glb_clean")
        cdirs = self._put(cdrv, "gc_j", f"{S1},{S2}", PIN_A)
        att = cdrv / q.BAKES_DIR / "gc_j.attempt-11111111.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(cdirs["pending"] / "gc_j.json"), att, cinp, fail_on=S2)
        att_glb = att / S1 / f"{C1}.glb"
        empty_out = cdrv / q.BAKES_DIR / "gc_j"
        for limit in (1, 100):
            hits = [0]

            def flaky_clean_is_file(path):
                if path == att_glb and hits[0] < limit:
                    hits[0] += 1
                    return False
                return orig_is_file(path)

            with patch.object(Path, "is_file", autospec=True, side_effect=flaky_clean_is_file):
                q._safe_cleanup_attempts(cdrv / q.BAKES_DIR, "gc_j", empty_out, {S1: C1, S2: C2}, PIN_A)
            self.assertTrue(att.is_dir())
            bake.checkpoint(att, S1, C1, PIN_A)

    def test_missing_or_truncated_manifest_blocks_false_final_promotion(self):
        # Astra #2: Saved review 1024px S1 with missing or truncated manifest must never be reused as final 2048px.
        for mode in ("missing", "truncated"):
            drv, inp = self._drive(f"ff_{mode}")
            dirs = self._put(drv, "ff_j", f"{S1},{S2}", PIN_A, purpose="review", strict=False, bake_res=1024)
            r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
            self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "ff_j.json")["partial_ships"]), (["ff_j"], [S1]))
            (dirs["failed"] / "ff_j.json").unlink()
            out_dir = drv / q.BAKES_DIR / "ff_j"
            mp = out_dir / "run_manifest.json"
            if mode == "missing":
                mp.unlink()
            else:
                mp.write_text("{truncated", encoding="utf-8")
            self._put(drv, "ff_j", f"{S1},{S2}", PIN_A, purpose="final", strict=True)
            final_spec, final_targets = q.validate_spec(bake.read(dirs["pending"] / "ff_j.json"), expected_id="ff_j")
            found, _ = q._collect_verified([out_dir], final_spec, final_targets, PIN_A)
            self.assertEqual(found, {})
            r2 = self._run(drv, worker_id=f"w-ff-{mode}")
            self.assertEqual((r2["done"], r2["failed"], list(r2["skipped"])), ([], [], ["ff_j"]))
            self.assertIn("run_manifest.json", r2["skipped"]["ff_j"])
            bake.checkpoint(out_dir, S1, C1, PIN_A)

    def test_heartbeat_file_prevents_takeover_past_lease_even_on_enoent_or_empty(self):
        # Astra #3 + Opus #1 + Opus Test Gap #1: Fresh hb file prevents takeover at t=310s on 300s lease.
        drv, _ = self._drive("hb_live")
        dirs = self._put(drv, "live_j", S1, PIN_A)
        now = [1_700_000_000.0]
        cp = dirs["active"] / "live_j.claim.json"
        orig_exists, orig_read = Path.exists, bake.read

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]):
            claimed_a = q.claim_next(drv, "tab-A", PIN_A, lease_sec=300)
            self.assertIsNotNone(claimed_a)
            jid, claim_a, _, _ = claimed_a
            hb_a = q._hb_path(dirs, jid, claim_a["nonce"])
            last_beat_a = [now[0], now[0]]
            lost_a = threading.Event()
            for _ in range(6):
                now[0] += 50.0
                self.assertTrue(q._beat_once(dirs, jid, cp, hb_a, claim_a, lost_a, [], last_beat_a))
            # At t=310s: claim_a initial timestamp is 310s old (>300s), but hb_a is 10s old!
            now[0] += 10.0
            self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
            self.assertEqual(q.queue_status(drv)["stale"], [])
            # One ENOENT on hb.exists() and one ENOENT on bake.read(hb) still keep Tab A's lease.
            read_miss = [1]

            def flaky_hb_read(path):
                if path == hb_a and read_miss[0] > 0:
                    read_miss[0] -= 1
                    raise FileNotFoundError("transient hb ENOENT")
                return orig_read(path)

            with patch.object(Path, "exists", autospec=True, side_effect=lambda p: False if p == hb_a else orig_exists(p)), \
                 patch.object(bake, "read", side_effect=flaky_hb_read):
                self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
            # Brief empty heartbeat file (JSONDecodeError) with recent mtime also prevents premature takeover.
            saved_hb_text = hb_a.read_text(encoding="utf-8")
            hb_a.write_text("", encoding="utf-8")
            os.utime(hb_a, (now[0], now[0]))
            self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
            hb_a.write_text(saved_hb_text, encoding="utf-8")
            # Once hb_a itself expires (t=610s > 300+300), Tab B takes over cleanly.
            now[0] += 300.0
            claimed_b = q.claim_next(drv, "tab-B", PIN_A, lease_sec=300)
            self.assertIsNotNone(claimed_b)
            self.assertEqual(bake.read(cp)["worker_id"], "tab-B")

    def test_publish_stall_past_lease_cannot_commit_done_or_delete_successor_claim(self):
        # Astra #4: Pause A 310s at _publish_safe on 300s lease; B takes over; A never writes done/ or deletes B's claim.
        drv, inp = self._drive("pub_stall")
        dirs = self._put(drv, "stall_j", S1, PIN_A)
        cp = dirs["active"] / "stall_j.claim.json"
        now = [1_700_000_000.0]
        orig_pub_safe = q._publish_safe
        b_claim = []

        def stalled_publish(stage, dst, *a, **kw):
            res = orig_pub_safe(stage, dst, *a, **kw)
            now[0] += 310.0
            claimed_b = q.claim_next(drv, "tab-B", PIN_A, lease_sec=300)
            self.assertIsNotNone(claimed_b)
            b_claim.append(claimed_b[1])
            self.assertEqual(q.claim_state(dirs, "stall_j", cp, "tab-B", claimed_b[1]["nonce"]), "owned")
            return res

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]), \
             patch.object(q, "_publish_safe", side_effect=stalled_publish):
            r_a = self._run(drv, worker_id="tab-A", lease_sec=300)
        self.assertEqual((r_a["done"], r_a["failed"]), ([], []))
        self.assertEqual(len(b_claim), 1)
        self.assertFalse((dirs["done"] / "stall_j.json").exists())
        self.assertTrue((dirs["pending"] / "stall_j.json").is_file())
        cur = bake.read(cp)
        self.assertEqual((cur["worker_id"], cur["nonce"]), ("tab-B", b_claim[0]["nonce"]))

    def test_done_receipt_eio_still_charges_ship_cap(self):
        # Astra #5: Cap=2; Job A publishes S1 then all done/ receipt writes fail with EIO -> Job B (2 ships) skipped.
        drv, inp = self._drive("done_eio_cap")
        dirs = self._put(drv, "j1_eio", S1, PIN_A)
        self._put(drv, "j2_two", f"{S2},{S3}", PIN_A)
        self._put(drv, "j3_one", S3, PIN_A)
        done_j1 = dirs["done"] / "j1_eio.json"
        orig_atomic = bake.atomic_json
        self.baked.clear()

        def fail_j1_done(path, data):
            if path == done_j1:
                raise OSError("persistent EIO writing done receipt")
            return orig_atomic(path, data)

        with patch.object(bake, "atomic_json", side_effect=fail_j1_done):
            res = self._run(drv, max_ships=2, worker_id="w-cap-eio")
        self.assertEqual((res["done"], res["failed"], res["ships"]), (["j3_one"], [], 2))
        self.assertIn("j1_eio", res["skipped"])
        self.assertIn("j2_two", res["skipped"])
        self.assertEqual(len(self.baked), 2)
        self.assertTrue((dirs["pending"] / "j2_two.json").is_file())
        bake.verify(drv / q.BAKES_DIR / "j1_eio", PIN_A, {S1: C1}, inp)
        bake.verify(drv / q.BAKES_DIR / "j3_one", PIN_A, {S3: C3}, inp)

    def test_destination_verify_catches_bad_publish_and_retries_transient_lookup(self):
        # (a) Opus Test Gap #2: Publish returns normally but leaves empty dst -> destination verify blocks false done/.
        drv0, _ = self._drive("bad_pub")
        d0 = self._put(drv0, "bp_j", S1, PIN_A)
        orig_pub = bake.publish

        def silent_bad_publish(stage, dst):
            if dst == drv0 / q.BAKES_DIR / "bp_j":
                dst.mkdir(parents=True, exist_ok=True)
                return
            return orig_pub(stage, dst)

        with patch.object(bake, "publish", side_effect=silent_bad_publish):
            r0 = self._run(drv0, worker_id="w-bp")
        self.assertEqual((r0["done"], r0["failed"]), ([], []))
        self.assertFalse((d0["done"] / "bp_j.json").exists())
        self.assertTrue((d0["pending"] / "bp_j.json").is_file())
        self.assertFalse((d0["active"] / "bp_j.claim.json").exists())
        self.assertTrue(any((drv0 / q.BAKES_DIR).glob("bp_j.attempt-*.tmp")))

        # (b) Opus #2: Single ENOENT on GLB or reference is_file() during destination verify retries and succeeds.
        orig_is_file = Path.is_file
        for target_kind in ("glb", "ref"):
            drv, inp = self._drive(f"dv_{target_kind}")
            self._put(drv, "dv_j", S1, PIN_A)
            out_dir = drv / q.BAKES_DIR / "dv_j"
            watch = (out_dir / S1 / f"{C1}.glb") if target_kind == "glb" else (inp / f"{S1}_b0.npz")
            glitched = [False]

            def one_dest_miss(path):
                if path == watch and not glitched[0] and orig_is_file(out_dir / "run_manifest.json"):
                    glitched[0] = True
                    return False
                return orig_is_file(path)

            with patch.object(Path, "is_file", autospec=True, side_effect=one_dest_miss):
                rd = self._run(drv, worker_id=f"w-dv-{target_kind}")
            self.assertTrue(glitched[0])
            self.assertEqual((rd["done"], rd["failed"]), (["dv_j"], []))
            bake.verify(out_dir, PIN_A, {S1: C1}, inp)

        # (c) Persistent destination-verify ENOENT releases claim and continues to the next job without stopping tab.
        drv_p, inp_p = self._drive("dv_pers")
        dp = self._put(drv_p, "dv1_p", S1, PIN_A)
        self._put(drv_p, "dv2_ok", S2, PIN_A)
        out_p = drv_p / q.BAKES_DIR / "dv1_p"
        watch_p = out_p / S1 / f"{C1}.glb"

        def persist_dest_miss(path):
            if path == watch_p:
                return False
            return orig_is_file(path)

        with patch.object(Path, "is_file", autospec=True, side_effect=persist_dest_miss):
            rp = self._run(drv_p, worker_id="w-dvp")
        self.assertEqual((rp["done"], rp["failed"]), (["dv2_ok"], []))
        self.assertIn("dv1_p", rp["skipped"])
        self.assertFalse((dp["active"] / "dv1_p.claim.json").exists())
        bake.verify(drv_p / q.BAKES_DIR / "dv2_ok", PIN_A, {S2: C2}, inp_p)

    def test_dir_stat_enoent_fails_closed_in_subset_guard_and_cleanup(self):
        # Astra R7 #1: One or persistent directory stat ENOENT must never bypass subset guard or delete verified attempt.
        drv, inp = self._drive("dir_stat")
        dirs = self._put(drv, "ds_j", f"{S1},{S2}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "ds_j.json")["partial_ships"]), (["ds_j"], [S1]))
        (dirs["failed"] / "ds_j.json").unlink()
        self._put(drv, "ds_j", S2, PIN_A)
        out_dir = drv / q.BAKES_DIR / "ds_j"
        orig_lstat, orig_is_dir = os.lstat, Path.is_dir
        for limit in (1, 100):
            hits = [0]

            def flaky_out_lstat(path, *a, **kw):
                if Path(path) == out_dir and hits[0] < limit:
                    hits[0] += 1
                    raise FileNotFoundError(path)
                return orig_lstat(path, *a, **kw)

            with patch.object(os, "lstat", side_effect=flaky_out_lstat), \
                 patch.object(Path, "is_dir", autospec=True, side_effect=lambda p: False if p == out_dir else orig_is_dir(p)):
                res = self._run(drv, worker_id=f"w-ds-{limit}")
            self.assertEqual((res["done"], res["failed"], list(res["skipped"])), ([], [], ["ds_j"]))
            bake.checkpoint(out_dir, S1, C1, PIN_A)

        # Directory stat ENOENT during _safe_cleanup_attempts must preserve the only verified attempt.
        cdrv, cinp = self._drive("dir_clean")
        cdirs = self._put(cdrv, "dc_j", f"{S1},{S2}", PIN_A)
        att = cdrv / q.BAKES_DIR / "dc_j.attempt-22222222.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(cdirs["pending"] / "dc_j.json"), att, cinp, fail_on=S2)
        empty_out = cdrv / q.BAKES_DIR / "dc_j"
        for limit in (1, 100):
            hits = [0]

            def flaky_att_lstat(path, *a, **kw):
                if Path(path) == att and hits[0] < limit:
                    hits[0] += 1
                    raise FileNotFoundError(path)
                return orig_lstat(path, *a, **kw)

            with patch.object(os, "lstat", side_effect=flaky_att_lstat):
                q._safe_cleanup_attempts(cdrv / q.BAKES_DIR, "dc_j", empty_out, {S1: C1, S2: C2}, PIN_A)
            self.assertTrue(att.is_dir())
            bake.checkpoint(att, S1, C1, PIN_A)

    def test_stalled_retry_rechecks_ownership_and_preserves_successor_hb(self):
        # Astra R7 #2 + Opus R7 Test Gap B: Stalled attempt #1 returning EIO must NOT retry publish, done/, or cp unlink.
        # (a) Stall attempt #1 of bake.publish 310s -> Tab B claims & renews -> EIO -> attempt #2 never runs.
        drv1, _ = self._drive("retry_pub")
        d1 = self._put(drv1, "rp_j", S1, PIN_A)
        cp1 = d1["active"] / "rp_j.claim.json"
        now1 = [1_700_000_000.0]
        orig_pub = bake.publish
        pub_calls = [0]
        b_info1 = []

        def stall_pub_eio(stage, dst):
            if dst == drv1 / q.BAKES_DIR / "rp_j":
                pub_calls[0] += 1
                if pub_calls[0] == 1:
                    now1[0] += 310.0
                    cb = q.claim_next(drv1, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(d1, "rp_j", cb[1]["nonce"])
                    q.replace_json(hb_b, dict(job_id="rp_j", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now1[0])))
                    b_info1.append((cb[1]["nonce"], hb_b))
                    raise OSError("EIO after stall")
            return orig_pub(stage, dst)

        with patch.object(time, "time", side_effect=lambda: now1[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now1[0]), \
             patch.object(bake, "publish", side_effect=stall_pub_eio):
            r1 = self._run(drv1, worker_id="tab-A", lease_sec=300)
        self.assertEqual((r1["done"], r1["failed"], pub_calls[0]), ([], [], 1))
        self.assertFalse((d1["done"] / "rp_j.json").exists())
        self.assertEqual(bake.read(cp1)["worker_id"], "tab-B")
        self.assertTrue(b_info1[0][1].is_file())

        # (b) Stall attempt #1 of done/ receipt write 310s -> Tab B claims & renews -> EIO -> attempt #2 never writes done/ or deletes B's hb.
        drv2, _ = self._drive("retry_done")
        d2 = self._put(drv2, "rd_j", S1, PIN_A)
        cp2 = d2["active"] / "rd_j.claim.json"
        done2 = d2["done"] / "rd_j.json"
        now2 = [1_700_000_000.0]
        orig_atomic = bake.atomic_json
        done_calls = [0]
        b_info2 = []

        def stall_done_eio(path, data):
            if path == done2:
                done_calls[0] += 1
                if done_calls[0] == 1:
                    now2[0] += 310.0
                    cb = q.claim_next(drv2, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(d2, "rd_j", cb[1]["nonce"])
                    orig_atomic(hb_b, dict(job_id="rd_j", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now2[0])))
                    b_info2.append((cb[1]["nonce"], hb_b))
                    raise OSError("EIO writing done after stall")
            return orig_atomic(path, data)

        with patch.object(time, "time", side_effect=lambda: now2[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now2[0]), \
             patch.object(bake, "atomic_json", side_effect=stall_done_eio):
            r2 = self._run(drv2, worker_id="tab-A", lease_sec=300)
        self.assertEqual((r2["done"], r2["failed"], done_calls[0]), ([], [], 1))
        self.assertFalse(done2.exists())
        self.assertEqual(bake.read(cp2)["worker_id"], "tab-B")
        self.assertTrue(b_info2[0][1].is_file())

        # (c) _unlink_claim_if_owned: unexpired non-owner cannot unlink B's cp, AND stalled unlink retry rechecks nonce.
        drv3, _ = self._drive("retry_unlink")
        d3 = self._put(drv3, "ru_j", S1, PIN_A)
        cp3 = d3["active"] / "ru_j.claim.json"
        now3 = [1_700_000_000.0]
        orig_unlink = Path.unlink
        with patch.object(time, "time", side_effect=lambda: now3[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now3[0]):
            ca = q.claim_next(drv3, "tab-A", PIN_A, lease_sec=300)
            self.assertIsNotNone(ca)
            nonce_a = ca[1]["nonce"]
            last_a = [now3[0], now3[0]]
            # Unexpired caller with wrong nonce must NOT delete cp3 (closes Opus Test Gap B).
            self.assertFalse(q._unlink_claim_if_owned(d3, "ru_j", cp3, "tab-A", "wrongnonce", last_a, 300, allow_terminal=True))
            self.assertTrue(cp3.is_file())
            # Stalled unlink attempt #1 -> Tab B takes over -> EIO -> retry #2 must NOT delete Tab B's cp3.
            unlink_hits = [0]

            def stall_unlink_eio(path, *a, **kw):
                if path == cp3 and unlink_hits[0] == 0:
                    unlink_hits[0] += 1
                    now3[0] += 310.0
                    cb = q.claim_next(drv3, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    raise OSError("EIO on cp unlink")
                return orig_unlink(path, *a, **kw)

            with patch.object(Path, "unlink", autospec=True, side_effect=stall_unlink_eio):
                self.assertFalse(q._unlink_claim_if_owned(d3, "ru_j", cp3, "tab-A", nonce_a, last_a, 300, allow_terminal=True))
            self.assertEqual(bake.read(cp3)["worker_id"], "tab-B")

    def test_empty_claim_read_and_four_hb_enoents_do_not_prematurely_takeover(self):
        # Astra R7 #3: At t=310s with 10s-old hb, empty claim read or 4 hb ENOENTs (with fresh metadata) must NOT take over.
        drv, _ = self._drive("hb_meta")
        dirs = self._put(drv, "hm_j", S1, PIN_A)
        cp = dirs["active"] / "hm_j.claim.json"
        now = [1_700_000_000.0]
        orig_read = bake.read

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]):
            ca = q.claim_next(drv, "tab-A", PIN_A, lease_sec=300)
            self.assertIsNotNone(ca)
            jid, claim_a, _, _ = ca
            hb_a = q._hb_path(dirs, jid, claim_a["nonce"])
            os.utime(cp, (now[0], now[0]))
            last_a = [now[0], now[0]]
            lost_a = threading.Event()
            for _ in range(6):
                now[0] += 50.0
                self.assertTrue(q._beat_once(dirs, jid, cp, hb_a, claim_a, lost_a, [], last_a))
                os.utime(hb_a, (now[0], now[0]))
            now[0] += 10.0  # t=310s: cp mtime is 310s old, hb_a is 10s old.
            # (a) One empty claim read (and persistent empty claim read while hb_a is fresh) must NOT take over.
            for empty_limit in (1, 10):
                hits = [0]

                def empty_cp_read(path):
                    if path == cp and hits[0] < empty_limit:
                        hits[0] += 1
                        raise ValueError("empty claim read")
                    return orig_read(path)

                with patch.object(bake, "read", side_effect=empty_cp_read):
                    self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
                self.assertEqual(bake.read(cp)["worker_id"], "tab-A")

            # (b) Four consecutive ENOENTs reading hb_a while hb_a metadata (lstat mtime) is fresh must NOT take over.
            hb_miss = [4]

            def four_hb_enoent(path):
                if path == hb_a and hb_miss[0] > 0:
                    hb_miss[0] -= 1
                    raise FileNotFoundError("transient hb read ENOENT")
                return orig_read(path)

            with patch.object(bake, "read", side_effect=four_hb_enoent):
                self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
            self.assertEqual(hb_miss[0], 0)
            self.assertEqual(bake.read(cp)["worker_id"], "tab-A")

    def test_uncertain_done_marker_eio_reserves_ship_cap_and_lost_unbaked_is_zero(self):
        # Astra R7 #4: Persistent EIO reading S1/.done.json through verify and recount reserves 1 ship under cap=2.
        drv, inp = self._drive("eio_recount")
        dirs = self._put(drv, "j1_rec", S1, PIN_A)
        self._put(drv, "j2_two", f"{S2},{S3}", PIN_A)
        self._put(drv, "j3_one", S3, PIN_A)
        orig_read = bake.read
        s1_saved = [False]
        self.baked.clear()

        def bake_then_eio(cmd, spec, out_dir):
            self.fake_bake(cmd, spec, out_dir, inp)
            if spec["job_id"] == "j1_rec":
                s1_saved[0] = True

        def eio_on_j1_marker(path):
            if s1_saved[0] and path.name == ".done.json" and path.parent.name == S1 and "j1_rec" in str(path):
                raise OSError("persistent EIO on .done.json")
            return orig_read(path)

        with patch.object(bake, "read", side_effect=eio_on_j1_marker):
            res = self._run(drv, max_ships=2, worker_id="w-rec", runner_fn=bake_then_eio)
        self.assertEqual((res["done"], res["failed"], res["ships"]), (["j3_one"], [], 2))
        self.assertIn("j1_rec", res["skipped"])
        self.assertIn("j2_two", res["skipped"])
        self.assertEqual(len(self.baked), 2)
        self.assertTrue((dirs["pending"] / "j2_two.json").is_file())

        # Opus R7/R8 ship-count check: lease lost before any ship is baked charges 0 ships even when runner returns normally.
        kdrv, _ = self._drive("lost_zero")
        kdirs = self._put(kdrv, "lz_j", f"{S1},{S2}", PIN_A)
        kcp = kdirs["active"] / "lz_j.claim.json"

        def lose_before_bake(_cmd, _spec, _out_dir):
            q.replace_json(kcp, q._mk_claim("lz_j", "other", "L4", 600, PIN_A, None))
            time.sleep(0.35)

        rk = self._run(kdrv, max_ships=2, lease_sec=1.0, worker_id="w-lz", runner_fn=lose_before_bake)
        self.assertEqual((rk["done"], rk["failed"], rk["ships"]), ([], [], 0))

        # Opus R8 #2: Failing before attempt_dir exists (e.g. station job missing cruiser input) charges 0 ships.
        ndrv, ninp = self._drive("no_attempt")
        self._put(ndrv, "na_station", ships="", pin=PIN_A, faction="station")
        self._put(ndrv, "na_two", f"{S1},{S2}", PIN_A)
        self.baked.clear()

        def fail_station_before_mkdir(cmd, spec, out_dir):
            if spec["job_id"] == "na_station":
                self.assertFalse(out_dir.exists())
                raise ValueError("Blocked targets: station (missing cruiser C15s_23)")
            return self.fake_bake(cmd, spec, out_dir, ninp)

        rna = self._run(ndrv, max_ships=2, worker_id="w-na", runner_fn=fail_station_before_mkdir)
        self.assertEqual((rna["failed"], rna["done"], rna["ships"]), (["na_station"], ["na_two"], 2))
        self.assertEqual(len(self.baked), 2)

    def test_resume_cutoff_mid_copy_always_resumes_cleanly(self):
        # Astra R7 #5 + Opus R7 Blocker: Disconnecting at every stage of _stage_verified copy never stalls later tabs.
        orig_copyfile, orig_write_run = shutil.copyfile, bake.write_run
        for cut_point in ("before_s1", "mid_s1", "after_s1", "mid_s2", "before_final_manifest"):
            drv, inp = self._drive(f"cut_{cut_point}")
            dirs = self._put(drv, "cut_j", f"{S1},{S2},{S3}", PIN_A)
            r0 = self._run(drv, worker_id="w-init", runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S3))
            self.assertEqual((r0["failed"], bake.read(dirs["failed"] / "cut_j.json")["partial_ships"]), (["cut_j"], [S1, S2]))
            (dirs["failed"] / "cut_j.json").unlink()
            self._put(drv, "cut_j", f"{S1},{S2},{S3}", PIN_A)

            s1_files, s2_files, wr_calls = [0], [0], [0]

            def cut_copyfile(src, dst, *a, **kw):
                s_str = str(src)
                if cut_point == "before_s1" and S1 in s_str:
                    raise OSError("disconnect before_s1")
                res = orig_copyfile(src, dst, *a, **kw)
                if S1 in s_str:
                    s1_files[0] += 1
                    if cut_point == "mid_s1" and s1_files[0] >= 2:
                        raise OSError("disconnect mid_s1")
                elif S2 in s_str:
                    s2_files[0] += 1
                    if cut_point == "after_s1" and s2_files[0] >= 1:
                        raise OSError("disconnect after_s1")
                    if cut_point == "mid_s2" and s2_files[0] >= 2:
                        raise OSError("disconnect mid_s2")
                return res

            def cut_write_run(out, *a, **kw):
                if ".attempt-" in str(out):
                    wr_calls[0] += 1
                    if cut_point == "before_final_manifest" and wr_calls[0] >= 2:
                        raise OSError("disconnect before_final_manifest")
                return orig_write_run(out, *a, **kw)

            self.baked.clear()
            with patch.object(shutil, "copyfile", side_effect=cut_copyfile), \
                 patch.object(bake, "write_run", side_effect=cut_write_run):
                rcut = self._run(drv, worker_id="w-cut")
            self.assertEqual((rcut["done"], rcut["failed"]), ([], []), f"cut_point={cut_point}")
            # Next tab MUST resume cleanly without skipping and bake ONLY S3.
            rres = self._run(drv, worker_id="w-res")
            self.assertEqual((rres["done"], rres["failed"]), (["cut_j"], []), f"cut_point={cut_point}")
            self.assertEqual([n for j, n in self.baked if j == "cut_j"], [S3], f"cut_point={cut_point}")
            self.assertEqual(list((drv / q.BAKES_DIR).glob("cut_j.*.tmp")), [])
            bake.verify(drv / q.BAKES_DIR / "cut_j", PIN_A, {S1: C1, S2: C2, S3: C3}, inp)

    def test_heartbeat_keeps_renewing_through_finalization(self):
        # Opus R7 Test Gap A: Heartbeat thread stays active and writes hb_path DURING _publish_safe finalization.
        drv, inp = self._drive("fin_hb")
        self._put(drv, "fh_j", S1, PIN_A)
        orig_pub_safe, orig_rep = q._publish_safe, q.replace_json
        in_publish = [False]
        beats_during_publish = [0]

        def track_hb_rep(path, data, *a, **kw):
            if in_publish[0] and path.name.startswith("fh_j.hb."):
                beats_during_publish[0] += 1
            return orig_rep(path, data, *a, **kw)

        def slow_publish(stage, dst, *a, **kw):
            in_publish[0] = True
            try:
                time.sleep(0.35)
                return orig_pub_safe(stage, dst, *a, **kw)
            finally:
                in_publish[0] = False

        with patch.object(q, "replace_json", side_effect=track_hb_rep), \
             patch.object(q, "_publish_safe", side_effect=slow_publish):
            res = self._run(drv, worker_id="w-fh", lease_sec=1.0)
        self.assertEqual((res["done"], res["failed"]), (["fh_j"], []))
        self.assertGreaterEqual(beats_during_publish[0], 1)
        bake.verify(drv / q.BAKES_DIR / "fh_j", PIN_A, {S1: C1}, inp)

    def test_takeover_retry_enoent_after_stall_cannot_overwrite_successor(self):
        # Astra R8 #1: Tab A stalls 310s during stale-claim takeover; Tab B claims & renews; A never overwrites B.
        # (a) ENOENT on attempt #1 after stall -> attempt #2 must abort via check_takeover.
        drv1, _ = self._drive("to_enoent")
        d1 = self._put(drv1, "to_j", S1, PIN_A)
        cp1 = d1["active"] / "to_j.claim.json"
        now1 = [1_700_000_000.0]
        stale1 = {**q._mk_claim("to_j", "dead", "L4", 300, PIN_A, bake.read(d1["pending"] / "to_j.json")),
                  "heartbeat_utc": q.utc_now(now1[0] - 400.0)}
        q.replace_json(cp1, stale1)
        orig_atomic = bake.atomic_json
        a_writes1, b_info1 = [0], []

        def stall_takeover_enoent(path, data):
            if path == cp1 and data.get("worker_id") == "tab-A":
                a_writes1[0] += 1
                if a_writes1[0] == 1:
                    now1[0] += 310.0
                    cb = q.claim_next(drv1, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(d1, "to_j", cb[1]["nonce"])
                    orig_atomic(hb_b, dict(job_id="to_j", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now1[0])))
                    b_info1.append((cb[1]["nonce"], hb_b))
                    raise FileNotFoundError("transient ENOENT after takeover stall")
            return orig_atomic(path, data)

        with patch.object(time, "time", side_effect=lambda: now1[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now1[0]), \
             patch.object(bake, "atomic_json", side_effect=stall_takeover_enoent):
            self.assertIsNone(q.claim_next(drv1, "tab-A", PIN_A, lease_sec=300))
        self.assertEqual(a_writes1[0], 1)
        self.assertEqual(len(b_info1), 1)
        self.assertEqual((bake.read(cp1)["worker_id"], bake.read(cp1)["nonce"]), ("tab-B", b_info1[0][0]))
        self.assertTrue(b_info1[0][1].is_file())

        # (b) Stall at os.fsync inside _atomic_json_checked (no exception!) -> pre-replace check aborts before os.replace.
        drv2, _ = self._drive("to_fsync")
        d2 = self._put(drv2, "to2_j", S1, PIN_A)
        cp2 = d2["active"] / "to2_j.claim.json"
        now2 = [1_700_000_000.0]
        stale2 = {**q._mk_claim("to2_j", "dead", "L4", 300, PIN_A, bake.read(d2["pending"] / "to2_j.json")),
                  "heartbeat_utc": q.utc_now(now2[0] - 400.0)}
        q.replace_json(cp2, stale2)
        orig_fsync = os.fsync
        in_hook, stalled, b_info2 = [False], [False], []

        def stall_takeover_fsync(fd):
            res = orig_fsync(fd)
            if not in_hook[0] and not stalled[0] and any(d2["active"].glob("*.tmp")):
                stalled[0] = True
                in_hook[0] = True
                try:
                    now2[0] += 310.0
                    cb = q.claim_next(drv2, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(d2, "to2_j", cb[1]["nonce"])
                    q.replace_json(hb_b, dict(job_id="to2_j", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now2[0])))
                    b_info2.append((cb[1]["nonce"], hb_b))
                finally:
                    in_hook[0] = False
            return res

        with patch.object(time, "time", side_effect=lambda: now2[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now2[0]), \
             patch.object(os, "fsync", side_effect=stall_takeover_fsync):
            self.assertIsNone(q.claim_next(drv2, "tab-A", PIN_A, lease_sec=300))
        self.assertTrue(stalled[0])
        self.assertEqual(len(b_info2), 1)
        self.assertEqual((bake.read(cp2)["worker_id"], bake.read(cp2)["nonce"]), ("tab-B", b_info2[0][0]))
        self.assertTrue(b_info2[0][1].is_file())

    def test_failed_receipt_fsync_stall_cannot_write_failed_or_delete_successor_attempt(self):
        # Astra R8 #2: Pause A at failed receipt fsync past lease; B claims, renews & stages; A never writes failed/ or deletes B.
        drv, inp = self._drive("fail_fsync")
        dirs = self._put(drv, "ff_s", S1, PIN_A)
        cp = dirs["active"] / "ff_s.claim.json"
        bakes_root = drv / q.BAKES_DIR
        now = [1_700_000_000.0]
        orig_fsync = os.fsync
        in_hook, stalled, b_state = [False], [False], []

        def stall_failed_receipt_fsync(fd):
            res = orig_fsync(fd)
            if not in_hook[0] and not stalled[0] and (dirs["failed"] / "ff_s.log").is_file() and any(dirs["failed"].glob("*.tmp")):
                stalled[0] = True
                in_hook[0] = True
                try:
                    now[0] += 310.0
                    cb = q.claim_next(drv, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(dirs, "ff_s", cb[1]["nonce"])
                    q.replace_json(hb_b, dict(job_id="ff_s", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now[0])))
                    b_attempt = bakes_root / cb[1]["attempt_dir"]
                    b_attempt.mkdir(parents=True, exist_ok=True)
                    (b_attempt / "staging.txt").write_text("tab-B in progress", encoding="utf-8")
                    b_state.append((cb[1]["nonce"], hb_b, b_attempt))
                finally:
                    in_hook[0] = False
            return res

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]), \
             patch.object(os, "fsync", side_effect=stall_failed_receipt_fsync):
            r_a = self._run(
                drv, worker_id="tab-A", lease_sec=300,
                runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S1),
            )
        self.assertTrue(stalled[0])
        self.assertEqual((r_a["done"], r_a["failed"]), ([], []))
        self.assertFalse((dirs["failed"] / "ff_s.json").exists())
        self.assertTrue((dirs["pending"] / "ff_s.json").is_file())
        self.assertEqual(len(b_state), 1)
        b_nonce, hb_b, b_attempt = b_state[0]
        self.assertEqual((bake.read(cp)["worker_id"], bake.read(cp)["nonce"]), ("tab-B", b_nonce))
        self.assertTrue(hb_b.is_file())
        self.assertTrue(b_attempt.is_dir())
        # Defensive check: even calling _safe_cleanup_attempts directly while B's claim is live preserves B's attempt.
        q._safe_cleanup_attempts(bakes_root, "ff_s", bakes_root / "ff_s", {S1: C1}, PIN_A, active_dir=dirs["active"])
        self.assertTrue(b_attempt.is_dir())

    def test_listdir_eio_and_unpinned_enoent_fail_closed_during_pin_and_seeding(self):
        # (a) Astra R8 #3: Four os.listdir EIOs during seeding must fail closed and never rebake/overwrite verified S1.
        drv, inp = self._drive("seed_eio")
        dirs = self._put(drv, "se_eio", f"{S1},{S2}", PIN_A)
        r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "se_eio.json")["partial_ships"]), (["se_eio"], [S1]))
        out_dir = drv / q.BAKES_DIR / "se_eio"
        s1_before = bake.checkpoint(out_dir, S1, C1, PIN_A)
        (dirs["failed"] / "se_eio.json").unlink()
        self._put(drv, "se_eio", f"{S1},{S2}", PIN_A)
        # Mutate S1's reference so an erroneous rebake would alter or break S1.
        (inp / f"{S1}_b0.npz").write_bytes(b"changed-s1-ref")
        bakes_root = drv / q.BAKES_DIR
        cp = dirs["active"] / "se_eio.claim.json"
        orig_listdir = os.listdir
        eio_left = [4]

        def seed_listdir_eio(path):
            if Path(path) == bakes_root and cp.is_file() and eio_left[0] > 0:
                eio_left[0] -= 1
                raise OSError("EIO listing bakes_root during seeding")
            return orig_listdir(path)

        self.baked.clear()
        with patch.object(os, "listdir", side_effect=seed_listdir_eio):
            r2 = self._run(drv, worker_id="w-seed-eio")
        self.assertEqual(eio_left[0], 0)
        self.assertEqual((r2["done"], r2["failed"], self.baked), ([], [], []))
        self.assertIn("se_eio", r2["skipped"])
        self.assertEqual(bake.checkpoint(out_dir, S1, C1, PIN_A), s1_before)

        # (b) Astra R8 #3 + Opus R8 #1: Unpinned job pin discovery fails closed on 4 listdir EIOs or 4 ENOENTs.
        udrv, uinp = self._drive("unpin_fc")
        udirs = self._put(udrv, "up_j", f"{S1},{S2}", PIN_A)
        ru1 = self._run(udrv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, uinp, fail_on=S2))
        self.assertEqual((ru1["failed"], bake.read(udirs["failed"] / "up_j.json")["partial_ships"]), (["up_j"], [S1]))
        uout = udrv / q.BAKES_DIR / "up_j"
        (udirs["failed"] / "up_j.json").unlink()
        self._put(udrv, "up_j", f"{S1},{S2}", "")  # No explicit pin in spec!
        # Case 1: 4 os.listdir EIOs on uout during PIN_B inspection.
        eio_u = [4]

        def pin_listdir_eio(path):
            if Path(path) == uout and eio_u[0] > 0:
                eio_u[0] -= 1
                raise OSError("EIO listing saved job dir")
            return orig_listdir(path)

        self.baked.clear()
        with patch.object(os, "listdir", side_effect=pin_listdir_eio):
            ru_eio = self._run(udrv, pin=PIN_B, worker_id="w-pinb-eio")
        self.assertEqual((ru_eio["done"], ru_eio["failed"], self.baked), ([], [], []))
        self.assertIn("up_j", ru_eio["skipped"])
        bake.checkpoint(uout, S1, C1, PIN_A)

        # Case 2 (Opus R8 #1): 4 ENOENTs reading run_manifest.json and S1/.done.json during PIN_B inspection.
        orig_read = bake.read
        miss_counts = {uout / "run_manifest.json": 4, uout / S1 / ".done.json": 4}

        def pin_four_enoents(path):
            if path in miss_counts and miss_counts[path] > 0:
                miss_counts[path] -= 1
                raise FileNotFoundError(path)
            return orig_read(path)

        self.baked.clear()
        with patch.object(bake, "read", side_effect=pin_four_enoents):
            ru_fnf = self._run(udrv, pin=PIN_B, worker_id="w-pinb-fnf")
        self.assertEqual((ru_fnf["done"], ru_fnf["failed"], self.baked), ([], [], []))
        self.assertIn("up_j", ru_fnf["skipped"])
        bake.checkpoint(uout, S1, C1, PIN_A)

    def test_four_hb_enoents_plus_lstat_eio_preserves_live_lease_and_hb(self):
        # Astra R8 #4: Four hb ENOENTs followed by 1 or persistent lstat EIO must NOT take over or erase A's heartbeat.
        drv, _ = self._drive("hb_lstat_eio")
        dirs = self._put(drv, "hl_j", S1, PIN_A)
        cp = dirs["active"] / "hl_j.claim.json"
        now = [1_700_000_000.0]
        orig_read, orig_lstat = bake.read, os.lstat

        with patch.object(time, "time", side_effect=lambda: now[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now[0]):
            ca = q.claim_next(drv, "tab-A", PIN_A, lease_sec=300)
            self.assertIsNotNone(ca)
            jid, claim_a, _, _ = ca
            hb_a = q._hb_path(dirs, jid, claim_a["nonce"])
            os.utime(cp, (now[0], now[0]))
            last_a = [now[0], now[0]]
            lost_a = threading.Event()
            for _ in range(6):
                now[0] += 50.0
                self.assertTrue(q._beat_once(dirs, jid, cp, hb_a, claim_a, lost_a, [], last_a))
                os.utime(hb_a, (now[0], now[0]))
            now[0] += 10.0  # t=310s: cp is 310s old, hb_a is 10s old on 300s lease.
            for lstat_eio_limit in (1, 10):
                hb_miss, lstat_hits = [4], [0]

                def four_hb_enoent(path):
                    if path == hb_a and hb_miss[0] > 0:
                        hb_miss[0] -= 1
                        raise FileNotFoundError("transient hb ENOENT")
                    return orig_read(path)

                def flaky_hb_lstat(path, *a, **kw):
                    if Path(path) == hb_a and hb_miss[0] == 0 and lstat_hits[0] < lstat_eio_limit:
                        lstat_hits[0] += 1
                        raise OSError("EIO on hb lstat")
                    return orig_lstat(path, *a, **kw)

                with patch.object(bake, "read", side_effect=four_hb_enoent), \
                     patch.object(os, "lstat", side_effect=flaky_hb_lstat):
                    self.assertIsNone(q.claim_next(drv, "tab-B", PIN_A, lease_sec=300))
                self.assertEqual(hb_miss[0], 0)
                self.assertGreaterEqual(lstat_hits[0], 1)
                self.assertEqual(bake.read(cp)["worker_id"], "tab-A")
                self.assertTrue(hb_a.is_file())

    def test_four_empty_done_marker_reads_retain_attempt_and_reserve_cap(self):
        # Astra R8 #5: Four+ empty reads of verified S1/.done.json must retain attempt in cleanup AND reserve cap=2.
        orig_read_text = Path.read_text
        # (a) Cleanup retention on 4 and persistent empty reads of att/S1/.done.json when out_dir lacks S1.
        cdrv, cinp = self._drive("emp_clean")
        cdirs = self._put(cdrv, "ec_j", f"{S1},{S2}", PIN_A)
        att = cdrv / q.BAKES_DIR / "ec_j.attempt-33333333.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(cdirs["pending"] / "ec_j.json"), att, cinp, fail_on=S2)
        att_marker = att / S1 / ".done.json"
        empty_out = cdrv / q.BAKES_DIR / "ec_j"
        for limit in (4, 100):
            hits = [0]

            def empty_clean_read(path, *a, **kw):
                if path == att_marker and hits[0] < limit:
                    hits[0] += 1
                    return ""
                return orig_read_text(path, *a, **kw)

            with patch.object(Path, "read_text", autospec=True, side_effect=empty_clean_read):
                q._safe_cleanup_attempts(cdrv / q.BAKES_DIR, "ec_j", empty_out, {S1: C1, S2: C2}, PIN_A)
            self.assertTrue(att.is_dir())
            bake.checkpoint(att, S1, C1, PIN_A)

        # (b) Persistent empty reads after S1 bakes reserve 1 ship under cap=2 so j2 (S2,S3) cannot run (total <= 2).
        drv, inp = self._drive("emp_cap")
        dirs = self._put(drv, "e1_one", S1, PIN_A)
        self._put(drv, "e2_two", f"{S2},{S3}", PIN_A)
        self._put(drv, "e3_one", S3, PIN_A)
        s1_done = [False]
        self.baked.clear()

        def bake_then_empty(cmd, spec, out_dir):
            self.fake_bake(cmd, spec, out_dir, inp)
            if spec["job_id"] == "e1_one":
                s1_done[0] = True

        def empty_s1_marker(path, *a, **kw):
            if s1_done[0] and path.name == ".done.json" and path.parent.name == S1 and "e1_one" in str(path):
                return ""
            return orig_read_text(path, *a, **kw)

        with patch.object(Path, "read_text", autospec=True, side_effect=empty_s1_marker):
            res = self._run(drv, max_ships=2, worker_id="w-emp-cap", runner_fn=bake_then_empty)
        self.assertEqual((res["done"], res["failed"], res["ships"]), (["e3_one"], [], 2))
        self.assertIn("e1_one", res["skipped"])
        self.assertIn("e2_two", res["skipped"])
        self.assertEqual(len(self.baked), 2)
        self.assertTrue((dirs["pending"] / "e2_two.json").is_file())
        e1_attempts = list((drv / q.BAKES_DIR).glob("e1_one.attempt-*.tmp"))
        self.assertEqual(len(e1_attempts), 1)
        bake.checkpoint(e1_attempts[0], S1, C1, PIN_A)

        # (c) Partial failure on S2 + persistent empty reads of verified S1/.done.json retains S1 and reserves cap=2.
        pdrv, pinp = self._drive("emp_part")
        pdirs = self._put(pdrv, "ep1_part", f"{S1},{S2}", PIN_A)
        self._put(pdrv, "ep2_two", f"{S2},{S3}", PIN_A)
        p_s1_done = [False]
        self.baked.clear()

        def partial_then_empty(cmd, spec, out_dir):
            def mark_s1(name, _od):
                if spec["job_id"] == "ep1_part" and name == S1:
                    p_s1_done[0] = True
            self.fake_bake(cmd, spec, out_dir, pinp, fail_on=S2 if spec["job_id"] == "ep1_part" else None, after_ship=mark_s1)

        def empty_part_marker(path, *a, **kw):
            if p_s1_done[0] and path.name == ".done.json" and path.parent.name == S1 and "ep1_part" in str(path):
                return ""
            return orig_read_text(path, *a, **kw)

        with patch.object(Path, "read_text", autospec=True, side_effect=empty_part_marker):
            rp = self._run(pdrv, max_ships=2, worker_id="w-emp-part", runner_fn=partial_then_empty)
        self.assertEqual(rp["done"], [])
        self.assertEqual(len(self.baked), 1)
        self.assertTrue((pdirs["pending"] / "ep2_two.json").is_file())
        ep1_attempts = list((pdrv / q.BAKES_DIR).glob("ep1_part.attempt-*.tmp"))
        self.assertEqual(len(ep1_attempts), 1)
        bake.checkpoint(ep1_attempts[0], S1, C1, PIN_A)

    def test_seeding_empty_manifest_marker_and_checkpoint_enoent_defer_and_data_file_empty_retains(self):
        # Astra R9 #1: Four empty reads of saved manifest or marker during seeding, or 4 ENOENTs rereading marker in checkpoint,
        # must defer safely and never rebake/overwrite verified S1.
        orig_read_text, orig_read = Path.read_text, bake.read
        for mode in ("empty_manifest", "empty_marker", "checkpoint_enoent"):
            drv, inp = self._drive(f"seed_fc_{mode}")
            dirs = self._put(drv, "sf_j", f"{S1},{S2}", PIN_A)
            r1 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
            self.assertEqual((r1["failed"], bake.read(dirs["failed"] / "sf_j.json")["partial_ships"]), (["sf_j"], [S1]))
            out_dir = drv / q.BAKES_DIR / "sf_j"
            s1_before = bake.checkpoint(out_dir, S1, C1, PIN_A)
            (dirs["failed"] / "sf_j.json").unlink()
            self._put(drv, "sf_j", f"{S1},{S2}", PIN_A)
            (inp / f"{S1}_b0.npz").write_bytes(b"changed-s1-ref")
            cp = dirs["active"] / "sf_j.claim.json"
            manifest_p = out_dir / "run_manifest.json"
            marker_p = out_dir / S1 / ".done.json"
            misses, seen_marker_in_seed = [4], [0]

            def flaky_text(path, *a, **kw):
                if cp.is_file() and misses[0] > 0:
                    if mode == "empty_manifest" and path == manifest_p:
                        misses[0] -= 1
                        return ""
                    if mode == "empty_marker" and path == marker_p:
                        misses[0] -= 1
                        return ""
                return orig_read_text(path, *a, **kw)

            def flaky_read(path):
                if mode == "checkpoint_enoent" and cp.is_file() and path == marker_p:
                    seen_marker_in_seed[0] += 1
                    # First read in _collect_verified succeeds; next 4 rereads inside bake.checkpoint raise ENOENT.
                    if seen_marker_in_seed[0] >= 2 and misses[0] > 0:
                        misses[0] -= 1
                        raise FileNotFoundError(path)
                return orig_read(path)

            self.baked.clear()
            with patch.object(Path, "read_text", autospec=True, side_effect=flaky_text), \
                 patch.object(bake, "read", side_effect=flaky_read):
                r2 = self._run(drv, worker_id=f"w-{mode}")
            self.assertEqual(misses[0], 0, f"mode={mode} did not trigger all 4 misses")
            self.assertEqual((r2["done"], r2["failed"], self.baked), ([], [], []), f"mode={mode}")
            self.assertIn("sf_j", r2["skipped"], f"mode={mode}")
            self.assertEqual(bake.checkpoint(out_dir, S1, C1, PIN_A), s1_before, f"mode={mode}")

        # Opus R9 #2: Four+ empty reads of a ship data file (GLB or manifest_entry.json) during cleanup never delete an unsaved attempt.
        cdrv, cinp = self._drive("data_empty")
        cdirs = self._put(cdrv, "de_j", f"{S1},{S2}", PIN_A)
        att = cdrv / q.BAKES_DIR / "de_j.attempt-44444444.tmp"
        with contextlib.suppress(RuntimeError):
            self.fake_bake([], bake.read(cdirs["pending"] / "de_j.json"), att, cinp, fail_on=S2)
        orig_digest = bake.digest

        def empty_glb_digest(path):
            if path == att / S1 / f"{C1}.glb":
                return "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
            return orig_digest(path)

        with patch.object(bake, "digest", side_effect=empty_glb_digest):
            q._safe_cleanup_attempts(cdrv / q.BAKES_DIR, "de_j", cdrv / q.BAKES_DIR / "de_j", {S1: C1, S2: C2}, PIN_A)
        self.assertTrue(att.is_dir())
        bake.checkpoint(att, S1, C1, PIN_A)

        # Opus R9 #5: Damaged leftover ship outside selection must NOT wedge a narrower job with "transient I/O error".
        for dmg_mode in ("trunc_done", "zero_done", "missing_glb"):
            odrv, oinp = self._drive(f"leftover_{dmg_mode}")
            odirs = self._put(odrv, "lo_j", f"{S1},{S2}", PIN_A)
            r0 = self._run(odrv, worker_id="w-lo0")
            self.assertEqual(r0["done"], ["lo_j"])
            (odirs["done"] / "lo_j.json").unlink()
            s2_dir = odrv / q.BAKES_DIR / "lo_j" / S2
            if dmg_mode == "trunc_done":
                (s2_dir / ".done.json").write_text("{truncated", encoding="utf-8")
            elif dmg_mode == "zero_done":
                (s2_dir / ".done.json").write_text("", encoding="utf-8")
            else:
                (s2_dir / f"{C2}.glb").unlink()
            self._put(odrv, "lo_j", S1, PIN_A)
            r_narrow = self._run(odrv, worker_id=f"w-lo-{dmg_mode}")
            self.assertEqual((r_narrow["done"], r_narrow["failed"]), (["lo_j"], []), f"dmg_mode={dmg_mode}")
            bake.verify(odrv / q.BAKES_DIR / "lo_j", PIN_A, {S1: C1}, oinp)

    def test_takeover_hb_stall_fresh_claim_fsync_stall_and_delayed_final_read(self):
        # (a) Astra R9 #2a + Opus R9 #3: Stall A 310s reading dead hb AFTER first held.assert_valid() in check_takeover.
        drv1, _ = self._drive("to_hb_stall")
        d1 = self._put(drv1, "th_j", S1, PIN_A)
        cp1 = d1["active"] / "th_j.claim.json"
        now1 = [1_700_000_000.0]
        stale1 = {**q._mk_claim("th_j", "dead", "L4", 300, PIN_A, bake.read(d1["pending"] / "th_j.json")),
                  "heartbeat_utc": q.utc_now(now1[0] - 400.0)}
        q.replace_json(cp1, stale1)
        dead_hb = q._hb_path(d1, "th_j", stale1["nonce"])
        q.replace_json(dead_hb, dict(job_id="th_j", worker_id="dead", nonce=stale1["nonce"], heartbeat_utc=q.utc_now(now1[0] - 400.0)))
        os.utime(dead_hb, (now1[0] - 400.0, now1[0] - 400.0))
        orig_read = bake.read
        hb_reads, stalled1, b_info1 = [0], [False], []

        def stall_on_check_takeover_hb(path):
            val = orig_read(path)
            if path == dead_hb:
                hb_reads[0] += 1
                # Read #1 is in _inspect, #2 is before_attempt, #3 is before_replace right before os.replace.
                if hb_reads[0] == 3 and not stalled1[0]:
                    stalled1[0] = True
                    now1[0] += 310.0
                    cb = q.claim_next(drv1, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    hb_b = q._hb_path(d1, "th_j", cb[1]["nonce"])
                    q.replace_json(hb_b, dict(job_id="th_j", worker_id="tab-B", nonce=cb[1]["nonce"], heartbeat_utc=q.utc_now(now1[0])))
                    b_info1.append((cb[1]["nonce"], hb_b))
            return val

        with patch.object(time, "time", side_effect=lambda: now1[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now1[0]), \
             patch.object(bake, "read", side_effect=stall_on_check_takeover_hb):
            self.assertIsNone(q.claim_next(drv1, "tab-A", PIN_A, lease_sec=300))
        self.assertTrue(stalled1[0])
        self.assertEqual((bake.read(cp1)["worker_id"], bake.read(cp1)["nonce"]), ("tab-B", b_info1[0][0]))
        self.assertTrue(b_info1[0][1].is_file())

        # (b) Astra R9 #2b: Stall first-claim create_exclusive_json fsync 310s -> A rejects expired claim; only B bakes S1.
        drv2, inp2 = self._drive("first_fsync")
        d2 = self._put(drv2, "ff1_j", S1, PIN_A)
        cp2 = d2["active"] / "ff1_j.claim.json"
        now2 = [1_700_000_000.0]
        orig_fsync = os.fsync
        stalled2 = [False]

        def stall_first_claim_fsync(fd):
            res = orig_fsync(fd)
            if not stalled2[0] and cp2.is_file():
                stalled2[0] = True
                now2[0] += 310.0
            return res

        self.baked.clear()
        with patch.object(time, "time", side_effect=lambda: now2[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now2[0]), \
             patch.object(os, "fsync", side_effect=stall_first_claim_fsync):
            r_a2 = self._run(drv2, worker_id="tab-A", lease_sec=300)
        self.assertTrue(stalled2[0])
        self.assertEqual((r_a2["done"], r_a2["failed"], self.baked), ([], [], []))
        self.assertIn("ff1_j", r_a2["skipped"])
        with patch.object(time, "time", side_effect=lambda: now2[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now2[0]):
            r_b2 = self._run(drv2, worker_id="tab-B", lease_sec=300)
        self.assertEqual((r_b2["done"], len(self.baked)), (["ff1_j"], 1))
        bake.verify(drv2 / q.BAKES_DIR / "ff1_j", PIN_A, {S1: C1}, inp2)

        # (c) Astra R9 #2c: Delayed bake.read(cp) at _assert_owned stalls 310s -> B claims -> A never writes failed/.
        drv3, inp3 = self._drive("delay_final_read")
        d3 = self._put(drv3, "df_j", S1, PIN_A)
        cp3 = d3["active"] / "df_j.claim.json"
        now3 = [1_700_000_000.0]
        in_hook3, stalled3, b_info3 = [False], [False], []

        def delay_final_cp_read(path):
            val = orig_read(path)
            if (
                not in_hook3[0]
                and not stalled3[0]
                and path == cp3
                and (d3["failed"] / "df_j.log").is_file()
                and any(d3["failed"].glob("*.tmp"))
            ):
                stalled3[0] = True
                in_hook3[0] = True
                try:
                    now3[0] += 310.0
                    cb = q.claim_next(drv3, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    b_info3.append(cb[1]["nonce"])
                finally:
                    in_hook3[0] = False
            return val

        with patch.object(time, "time", side_effect=lambda: now3[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now3[0]), \
             patch.object(bake, "read", side_effect=delay_final_cp_read):
            r_a3 = self._run(
                drv3, worker_id="tab-A", lease_sec=300,
                runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp3, fail_on=S1),
            )
        self.assertTrue(stalled3[0])
        self.assertEqual((r_a3["done"], r_a3["failed"]), ([], []))
        self.assertFalse((d3["failed"] / "df_j.json").exists())
        self.assertEqual((bake.read(cp3)["worker_id"], bake.read(cp3)["nonce"]), ("tab-B", b_info3[0]))

        # (d) Opus R9 #4 + Test Gap #1: Slow _inspect (>300s) before fresh create_exclusive_json prints SKIP and aborts cleanly.
        drv4, _ = self._drive("slow_inspect")
        self._put(drv4, "si_j", S1, PIN_A)
        now4 = [1_700_000_000.0]
        orig_inspect = q._inspect

        def slow_inspect(*a, **kw):
            res = orig_inspect(*a, **kw)
            now4[0] += 310.0
            return res

        with patch.object(time, "time", side_effect=lambda: now4[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now4[0]), \
             patch.object(q, "_inspect", side_effect=slow_inspect):
            r4 = self._run(drv4, worker_id="tab-A", lease_sec=300)
        self.assertEqual((r4["done"], r4["failed"]), ([], []))
        self.assertIn("si_j", r4["skipped"])
        self.assertIn("SKIP si_j: claim expired before launch", self.out.getvalue())

        # (e) Opus R9 Test Gap #2: Stall at failed/<jid>.log fsync past lease -> B writes its log -> A does NOT overwrite B's log.
        drv5, inp5 = self._drive("fail_log_fsync")
        d5 = self._put(drv5, "fl_j", S1, PIN_A)
        cp5 = d5["active"] / "fl_j.claim.json"
        log5 = d5["failed"] / "fl_j.log"
        now5 = [1_700_000_000.0]
        in_hook5, stalled5 = [False], [False]

        def stall_fail_log_fsync(fd):
            res = orig_fsync(fd)
            if not in_hook5[0] and not stalled5[0] and not log5.exists() and any(d5["failed"].glob("*.tmp")):
                stalled5[0] = True
                in_hook5[0] = True
                try:
                    now5[0] += 310.0
                    cb = q.claim_next(drv5, "tab-B", PIN_A, lease_sec=300)
                    self.assertIsNotNone(cb)
                    log5.write_text("TAB-B LOG", encoding="utf-8")
                finally:
                    in_hook5[0] = False
            return res

        with patch.object(time, "time", side_effect=lambda: now5[0]), \
             patch.object(time, "monotonic", side_effect=lambda: now5[0]), \
             patch.object(os, "fsync", side_effect=stall_fail_log_fsync):
            r_a5 = self._run(
                drv5, worker_id="tab-A", lease_sec=300,
                runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp5, fail_on=S1),
            )
        self.assertTrue(stalled5[0])
        self.assertEqual((r_a5["done"], r_a5["failed"]), ([], []))
        self.assertEqual(log5.read_text(encoding="utf-8"), "TAB-B LOG")
        self.assertEqual(bake.read(cp5)["worker_id"], "tab-B")

    def test_rebaked_seeded_ship_charges_ship_cap(self):
        # Astra R9 #3: One empty staged S1 marker read in runner planning rebakes S1; S2 fails; budget=2 skips j2 (S2,S3).
        drv, inp = self._drive("rebake_cap")
        dirs = self._put(drv, "rc1_j", f"{S1},{S2}", PIN_A)
        r0 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
        self.assertEqual((r0["failed"], bake.read(dirs["failed"] / "rc1_j.json")["partial_ships"]), (["rc1_j"], [S1]))
        (dirs["failed"] / "rc1_j.json").unlink()
        self._put(drv, "rc1_j", f"{S1},{S2}", PIN_A)
        self._put(drv, "rc2_two", f"{S2},{S3}", PIN_A)
        self._put(drv, "rc3_one", S3, PIN_A)
        orig_read_text = Path.read_text
        in_runner, glitched = [False], [False]

        def runner_wrap(cmd, spec, out_dir):
            in_runner[0] = True
            try:
                return self.fake_bake(cmd, spec, out_dir, inp, fail_on=S2 if spec["job_id"] == "rc1_j" else None)
            finally:
                in_runner[0] = False

        def one_empty_in_plan(path, *a, **kw):
            if in_runner[0] and not glitched[0] and path.name == ".done.json" and path.parent.name == S1 and ".attempt-" in str(path):
                glitched[0] = True
                return ""
            return orig_read_text(path, *a, **kw)

        self.baked.clear()
        with patch.object(Path, "read_text", autospec=True, side_effect=one_empty_in_plan):
            res = self._run(drv, max_ships=2, worker_id="w-rcap", runner_fn=runner_wrap)
        self.assertTrue(glitched[0])
        self.assertEqual((res["failed"], res["done"], res["ships"]), (["rc1_j"], ["rc3_one"], 2))
        self.assertIn("rc2_two", res["skipped"])
        self.assertTrue((dirs["pending"] / "rc2_two.json").is_file())
        self.assertEqual(len(self.baked), 2)

    def test_pending_json_empty_read_retries_and_defers_without_deleting_job(self):
        # Astra R9 #4 + Opus R9 #1: Empty read(s) of valid pending JSON retry & succeed (1-3) or defer cleanly (4+) without failing.
        orig_read_text = Path.read_text
        for empty_hits, expect_done in ((1, True), (3, True), (10, False)):
            drv, inp = self._drive(f"pend_emp_{empty_hits}")
            dirs = self._put(drv, "pe_j", S1, PIN_A)
            pend_p = dirs["pending"] / "pe_j.json"
            rem = [empty_hits]

            def flaky_pend(path, *a, **kw):
                if path == pend_p and rem[0] > 0:
                    rem[0] -= 1
                    return ""
                return orig_read_text(path, *a, **kw)

            with patch.object(Path, "read_text", autospec=True, side_effect=flaky_pend):
                res = self._run(drv, worker_id=f"w-pe-{empty_hits}")
            self.assertEqual(res["failed"], [], f"empty_hits={empty_hits}")
            self.assertEqual(list(dirs["failed"].iterdir()), [], f"empty_hits={empty_hits}")
            if expect_done:
                self.assertEqual(res["done"], ["pe_j"], f"empty_hits={empty_hits}")
                bake.verify(drv / q.BAKES_DIR / "pe_j", PIN_A, {S1: C1}, inp)
            else:
                self.assertEqual(res["done"], [], f"empty_hits={empty_hits}")
                self.assertIn("pe_j", res["skipped"])
                self.assertTrue(pend_p.is_file())
                self.assertEqual(list(dirs["active"].iterdir()), [])
                # Once empty reads clear, the next pass completes the deferred job cleanly.
                r_next = self._run(drv, worker_id="w-pe-next")
                self.assertEqual((r_next["done"], r_next["failed"]), (["pe_j"], []))
                bake.verify(drv / q.BAKES_DIR / "pe_j", PIN_A, {S1: C1}, inp)

    def test_seed_copy_enoent_and_checkpoint_empty_data_reads_preserve_saved_ship(self):
        # Astra R10 #1 & #2: Save S1, fail S2, change S1 ref, requeue at PIN_A.
        # (a) 4 ENOENTs opening saved S1/.done.json during copy must defer (never skip & rebake S1).
        # (b) 1 or persistent empty binary read of manifest_entry.json during hashing must preserve S1 (never rebake).
        # (c) 1 or persistent empty text read of log_reference.txt during checkpoint must preserve S1 (never rebake).
        orig_copyfile = shutil.copyfile
        orig_open = Path.open
        orig_read_text = Path.read_text

        for mode in ("copy_done_4_enoent", "bin_manifest_1", "bin_manifest_pers", "txt_ref_1", "txt_ref_pers"):
            drv, inp = self._drive(f"r10_{mode}")
            dirs = self._put(drv, "r10_j", f"{S1},{S2}", PIN_A)
            r0 = self._run(drv, runner_fn=lambda c, s, o: self.fake_bake(c, s, o, inp, fail_on=S2))
            self.assertEqual((r0["failed"], bake.read(dirs["failed"] / "r10_j.json")["partial_ships"]), (["r10_j"], [S1]))
            out_dir = drv / q.BAKES_DIR / "r10_j"
            s1_before = bake.checkpoint(out_dir, S1, C1, PIN_A)
            (dirs["failed"] / "r10_j.json").unlink()
            self._put(drv, "r10_j", f"{S1},{S2}", PIN_A)
            (inp / f"{S1}_b0.npz").write_bytes(b"changed-s1-ref")
            cp = dirs["active"] / "r10_j.claim.json"
            done_p = out_dir / S1 / ".done.json"
            me_p = out_dir / S1 / "manifest_entry.json"
            ref_p = out_dir / S1 / "log_reference.txt"
            hits = [0]

            def flaky_copyfile(src, dst, *a, **kw):
                if mode == "copy_done_4_enoent" and Path(src) == done_p and hits[0] < 4:
                    hits[0] += 1
                    raise FileNotFoundError(src)
                return orig_copyfile(src, dst, *a, **kw)

            def flaky_open(path, *a, **kw):
                if cp.is_file() and path == me_p and ((mode == "bin_manifest_1" and hits[0] < 1) or mode == "bin_manifest_pers"):
                    if "b" in (a[0] if a else kw.get("mode", "r")):
                        hits[0] += 1
                        return io.BytesIO(b"")
                return orig_open(path, *a, **kw)

            def flaky_read_text(path, *a, **kw):
                if cp.is_file() and path == ref_p and ((mode == "txt_ref_1" and hits[0] < 1) or mode == "txt_ref_pers"):
                    hits[0] += 1
                    return ""
                return orig_read_text(path, *a, **kw)

            self.baked.clear()
            with patch.object(shutil, "copyfile", side_effect=flaky_copyfile), \
                 patch.object(Path, "open", autospec=True, side_effect=flaky_open), \
                 patch.object(Path, "read_text", autospec=True, side_effect=flaky_read_text):
                res = self._run(drv, worker_id=f"w-{mode}")
            self.assertGreaterEqual(hits[0], 4 if mode == "copy_done_4_enoent" else 1, f"mode={mode}")
            self.assertEqual(res["done"], [], f"mode={mode} falsely completed over changed S1")
            self.assertEqual(self.baked, [], f"mode={mode} rebaked S1 instead of preserving it")
            self.assertEqual(bake.checkpoint(out_dir, S1, C1, PIN_A), s1_before, f"mode={mode} altered saved S1")
            if mode in ("copy_done_4_enoent", "bin_manifest_pers", "txt_ref_pers"):
                self.assertEqual(res["failed"], [], f"mode={mode} should defer, not fail")
                self.assertIn("r10_j", res["skipped"], f"mode={mode}")

        # Opus R11 follow-up: non-UTF8 bytes in S2/.done.json must recover (rebake only S2, keeping S1) instead of wedging.
        udrv, uinp = self._drive("non_utf8_done")
        udirs = self._put(udrv, "nu_j", f"{S1},{S2}", PIN_A)
        self.assertEqual(self._run(udrv, worker_id="w-nu0")["done"], ["nu_j"])
        (udirs["done"] / "nu_j.json").unlink()
        self._put(udrv, "nu_j", f"{S1},{S2}", PIN_A)
        (udrv / q.BAKES_DIR / "nu_j" / S2 / ".done.json").write_bytes(b"\xff\xfe\x00\x80")
        self.baked.clear()
        r_nu = self._run(udrv, worker_id="w-nu1")
        self.assertEqual((r_nu["done"], r_nu["failed"]), (["nu_j"], []))
        self.assertEqual([n for j, n in self.baked if j == "nu_j"], [S2])
        bake.verify(udrv / q.BAKES_DIR / "nu_j", PIN_A, {S1: C1, S2: C2}, uinp)


if __name__ == "__main__":
    unittest.main(verbosity=2)
