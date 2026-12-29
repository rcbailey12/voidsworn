"""Multi-ship Google Drive queue loop with atomic claims for 1-3 parallel Colab L4 tabs."""
import argparse, contextlib, datetime, hashlib, json, os, re, secrets, shutil, signal, socket, sys, threading, time
from pathlib import Path
from subprocess import CalledProcessError, PIPE, Popen, STDOUT
if str(d := Path(__file__).resolve().parent) not in sys.path: sys.path.insert(0, str(d))
import colab_bake_runner as bake  # noqa: E402
QUEUE_DIR, BAKES_DIR, INPUTS_DIR, BUCKETS = "voidsworn_queue", "voidsworn_bakes", "voidsworn_inputs", ("pending", "active", "done", "failed")
JOB_RE, PIN_RE, VALID_RES = re.compile(r"^[A-Za-z0-9_-]{1,64}$"), re.compile(r"^[0-9a-f]{40}$"), (1024, 2048, 4096, 8192, 16384)
BAD_DATA = tuple(e for e in bake.ERRORS if e is not OSError) + (FileNotFoundError,)
def utc_now(ts=None): return datetime.datetime.fromtimestamp(time.time() if ts is None else ts, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
def _io_retry(fn, *args, **kw):
    for w in (0.02, 0.04, 0.06, 0):
        try: return fn(*args, **kw)
        except OSError as exc:
            if not w or isinstance(exc, (FileExistsError, FileNotFoundError)): raise
            time.sleep(w)
def replace_json(path, data): return _io_retry(bake.atomic_json, path, data)
def _unlink_safe(path):
    with contextlib.suppress(OSError): _io_retry(path.unlink, missing_ok=True)
def _safe_items(folder, suffix=".json"):
    return [(p.name[:-len(suffix)], p) for p in sorted(folder.glob("*" + suffix))
            if not p.is_symlink() and p.resolve().parent == folder.resolve() and JOB_RE.fullmatch(p.name[:-len(suffix)])]
def queue_dirs(drive_root):
    bake.require(not (q := Path(drive_root) / QUEUE_DIR).is_symlink(), f"Symlink {q}")
    for d in (dirs := {b: q / b for b in BUCKETS}).values(): d.mkdir(parents=True, exist_ok=True)
    bake.require(all(not d.is_symlink() and d.resolve().parent == q.resolve() for d in dirs.values()), f"Symlink in {q}")
    return dirs
def _is_terminal(dirs, jid): return (dirs["done"] / f"{jid}.json").exists() or (dirs["failed"] / f"{jid}.json").exists()
def _candidates(dirs, idx=1, cnt=1):
    ids = sorted({j for j, _ in _safe_items(dirs["pending"])} | {j for j, _ in _safe_items(dirs["active"], ".claim.json")})
    return [j for j in ids if not _is_terminal(dirs, j) and (cnt == 1 or int.from_bytes(hashlib.sha256(j.encode()).digest()[:4], "big") % cnt == idx - 1)]
def validate_spec(spec, expected_id=None):
    bake.require(isinstance(spec, dict), "Job spec must be a JSON object")
    jid, fac, raw, pur = spec.get("job_id"), spec.get("faction", "all"), spec.get("ships", ""), spec.get("purpose", "review")
    strict, res, pin = spec.get("strict", True), spec.get("bake_res"), ("" if (rp := spec.get("pin")) is None else rp.lower() if isinstance(rp, str) else "?")
    bake.require(isinstance(jid, str) and JOB_RE.fullmatch(jid) and (expected_id is None or jid == expected_id), f"Invalid job_id {jid!r}")
    bake.require(isinstance(fac, str) and isinstance(raw, str) and pur in ("review", "final") and isinstance(strict, bool), "Invalid spec")
    ships = ",".join(s.strip() for s in raw.split(",") if s.strip())
    bake.require((not pin or PIN_RE.fullmatch(pin)) and (res is None or type(res) is int and res in VALID_RES and not strict and ships), "Invalid pin/res")
    return dict(job_id=jid, faction=fac, ships=ships, purpose=pur, strict=strict, pin=pin, bake_res=res), bake.select(fac, ships)
def create_exclusive_json(path, data):
    try: fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError: return False
    try:
        with os.fdopen(fd, "wb", buffering=0) as f:
            f.write((json.dumps(data, sort_keys=True, indent=2, allow_nan=False) + "\n").encode())
            os.fsync(f.fileno())
        return True
    except BaseException:
        _unlink_safe(path)
        raise
def claim_state(dirs, jid, cp, worker_id, nonce, retries=1):
    for i in range(retries):
        try: cur = None if _is_terminal(dirs, jid) or cp.is_symlink() else bake.read(cp)
        except FileNotFoundError: return "lost"
        except (OSError, ValueError):
            if i + 1 >= retries: return "unknown"
            time.sleep(0.02 * (i + 1))
        else: return "owned" if isinstance(cur, dict) and cur.get("worker_id") == worker_id and cur.get("nonce") == nonce else "lost"
def _read_claim(path, default_lease, now):
    if path.is_symlink() or not path.exists(): return None, False
    try: return (d := bake.read(path)), datetime.datetime.fromisoformat(d["heartbeat_utc"]).timestamp() + float(d["lease_sec"]) < now
    except OSError: return {}, False
    except (ValueError, KeyError, TypeError):
        with contextlib.suppress(OSError): return {}, path.stat().st_mtime + default_lease < now
        return {}, False
def _mk_claim(job_id, worker_id, gpu, lease_sec, pin, spec, prev=None):
    n, t, ex = secrets.token_hex(12), utc_now(), ({"taken_over_from": prev.get("worker_id", "?")} if isinstance(prev, dict) else {})
    return dict(job_id=job_id, worker_id=worker_id, nonce=n, pin=pin, attempt_dir=f"{job_id}.attempt-{n[:8]}.tmp",
                claimed_utc=t, heartbeat_utc=t, lease_sec=int(lease_sec), gpu=gpu, spec=spec, **ex)
@contextlib.contextmanager
def _job_lock(dirs, jid, worker_id, lease_sec, wait_sec=0.3):
    lock, held, end = bake.safe_file(dirs["active"], f"{jid}.takeover.lock"), False, time.monotonic() + wait_sec
    while True:
        with contextlib.suppress(OSError):
            if (held := create_exclusive_json(lock, dict(worker_id=worker_id, created_utc=utc_now()))): break
            if lock.stat().st_mtime + min(lease_sec, 300) < time.time(): lock.unlink(missing_ok=True)
        if time.monotonic() >= end: break
        time.sleep(0.03)
    try: yield held
    finally:
        if held: _unlink_safe(lock)
def _job_bakes(bakes_root, jid, exclude=None):
    return [b for b in (bakes_root / jid, *sorted(bakes_root.glob(f"{jid}.attempt-*.tmp"))) if b != exclude and b.is_dir() and not b.is_symlink()]
def _seed_attempt(bakes_root, jid, attempt_dir, spec, targets, tab_pin, inp):
    for src in sorted(_job_bakes(bakes_root, jid, attempt_dir), key=lambda b: sum((b / n / ".done.json").is_file() for n in targets), reverse=True):
        try:
            _io_retry(bake.verify, src, tab_pin, targets, inp, partial=True, bake_res=spec["bake_res"], purpose=spec["purpose"])
            bake.require(all(not p.is_symlink() and p.resolve().is_relative_to(src.resolve()) for p in src.rglob("*")), f"Link in {src}")
            return _io_retry(shutil.copytree, src, attempt_dir, dirs_exist_ok=True, ignore=shutil.ignore_patterns("*.tmp"))
        except BAD_DATA: continue
def _publish_safe(stage, dst):
    def pub():
        if stage.exists(): bake.publish(stage, dst)
    _io_retry(pub)
def _inspect(dirs, bakes_root, jid, lease_sec, pin, rem):
    pend, cp = bake.safe_file(dirs["pending"], f"{jid}.json"), bake.safe_file(dirs["active"], f"{jid}.claim.json")
    old, stale = _read_claim(cp, lease_sec, time.time())
    if old is not None and not stale: return "active", old.get("worker_id", "unknown"), None, None, None, pend, cp
    try: raw = _io_retry(bake.read, pend) if pend.exists() else (old.get("spec") if isinstance(old, dict) else None)
    except FileNotFoundError: raw = old.get("spec") if isinstance(old, dict) else None
    except ValueError: raw = None
    if raw is None and old is None and not pend.exists(): return "gone", None, None, None, None, pend, cp
    try: spec, targets = validate_spec(raw, expected_id=jid)
    except BAD_DATA: return "invalid", old, raw, None, None, pend, cp
    pins = {p for p in (old.get("pin") if isinstance(old, dict) else "", spec["pin"]) if isinstance(p, str) and PIN_RE.fullmatch(p)}
    for b in _job_bakes(bakes_root, jid):
        for p in (b / "run_manifest.json", *b.glob("*/.done.json")):
            if p.is_symlink() or p.parent.is_symlink() or not p.exists(): continue
            with contextlib.suppress(*BAD_DATA):
                if PIN_RE.fullmatch(sha := str(_io_retry(bake.read, p).get("git_sha", ""))): pins.add(sha)
    if pins and pins != {pin}: return "skip", f"pinned to {sorted(pins)[0]} (set PIN={sorted(pins)[0]} in cell 3)", None, None, targets, pend, cp
    if len(targets) > rem: return "skip", f"needs {len(targets)} ship(s) (budget {rem})", None, None, targets, pend, cp
    return "ready", old, raw, spec, targets, pend, cp
def claim_next(drive_root, worker_id, pin, gpu="unknown", lease_sec=5400, settle_sec=0.0, tab_index=1, tab_count=1, remaining_ships=5, skipped=None):
    dirs, bakes_root = queue_dirs(drive_root), Path(drive_root) / BAKES_DIR
    bake.require(1 <= tab_index <= tab_count and not bakes_root.is_symlink(), f"Invalid tab shard {tab_index}/{tab_count}")
    for jid in _candidates(dirs, tab_index, tab_count):
        if skipped and jid in skipped: continue
        with _job_lock(dirs, jid, worker_id, lease_sec) as held:
            if not held or _is_terminal(dirs, jid): continue
            try:
                kind, cur, raw, spec, targets, pend, cp = _inspect(dirs, bakes_root, jid, lease_sec, pin, remaining_ships)
                if kind in ("ready", "invalid"):
                    claim = _mk_claim(jid, worker_id, gpu, lease_sec, pin, raw, cur)
                    if cur is not None: replace_json(cp, claim)
                    elif not (pend.exists() and _io_retry(create_exclusive_json, cp, claim)): continue
            except OSError as exc: kind, cur = "skip", f"transient I/O error: {exc}"
            if kind == "skip":
                print(f"SKIP {jid}: {cur}", flush=True)
                if skipped is not None: skipped[jid] = cur
            if kind not in ("ready", "invalid"): continue
        if settle_sec > 0: time.sleep(settle_sec)
        if claim_state(dirs, jid, cp, worker_id, claim["nonce"], 4) == "owned" and (cur is not None or pend.exists()): return jid, claim, spec, targets
def _runner_cmd(out_dir, spec, pin, inputs):
    cmd = bake.python(bake.__file__, "--pin", pin, "--out-dir", out_dir, "--inputs", inputs, "--faction", spec["faction"], "--purpose", spec["purpose"])
    return cmd + (["--strict"] if spec.get("strict") else []) + (["--ships", spec["ships"]] if spec.get("ships") else []) + (
        ["--bake-res", str(spec["bake_res"])] if spec.get("bake_res") is not None else [])
def _stop_proc(proc):
    with contextlib.suppress(OSError):
        if proc.poll() is None and hasattr(os, "killpg"): os.killpg(proc.pid, signal.SIGTERM)
        elif proc.poll() is None: proc.terminate()
def _run_child(cmd, lost_evt, proc_box):
    out = []
    with Popen(list(map(str, cmd)), stdout=PIPE, stderr=STDOUT, text=True, errors="replace", start_new_session=os.name == "posix") as proc:
        proc_box.append(proc)
        if lost_evt.is_set(): _stop_proc(proc)
        for line in proc.stdout:
            out.append(line)
            print(line, end="", flush=True)
    bake.require(lost_evt.is_set() or proc.returncode == 0, f"colab_bake_runner exited {proc.returncode}\n{''.join(out)[-4000:]}")
    return "".join(out)
def _beat(dirs, jid, cp, claim, stop_evt, lost_evt, proc_box):
    wid, nonce, ls = claim["worker_id"], claim["nonce"], claim["lease_sec"]
    while not stop_evt.wait(max(0.05, min(60.0, float(ls) / 6.0))):
        try:
            with _job_lock(dirs, jid, wid, ls) as held:
                if stop_evt.is_set(): return
                if not held or (st := claim_state(dirs, jid, cp, wid, nonce)) == "unknown": print(f"HEARTBEAT WARN {jid}: keeping lease", flush=True)
                elif st == "owned": replace_json(cp, {**claim, "heartbeat_utc": utc_now()})
                else:
                    lost_evt.set()
                    if proc_box: _stop_proc(proc_box[0])
                    return
        except OSError as exc: print(f"HEARTBEAT WARN {jid}: {exc}, keeping lease", flush=True)
def queue_status(drive_root):
    dirs, now = queue_dirs(drive_root), time.time()
    cl = [(j, exp) for j, cp in _safe_items(dirs["active"], ".claim.json") if not _is_terminal(dirs, j)
          for d, exp in [_read_claim(cp, 5400, now)] if d is not None]
    st = {b: [j for j, _ in _safe_items(dirs[b]) if b != "pending" or not _is_terminal(dirs, j)] for b in ("pending", "done", "failed")}
    st.update(active=[j for j, _ in cl], stale=[j for j, e in cl if e])
    print(f"Queue: pending={len(st['pending'])} active={len(st['active'])} (stale={len(st['stale'])}) done={len(st['done'])} failed={len(st['failed'])}")
    return st
def run_loop(drive_root, pin="", max_ships=5, lease_sec=5400, worker_id=None, gpu=None, settle_sec=None,
             runner_fn=None, inputs_dir=None, dry_run=False, tab_index=1, tab_count=1):
    drive_root, dirs, res = Path(drive_root), queue_dirs(drive_root), dict(done=[], failed=[], skipped={}, ships=0)
    bakes_root, inputs, tab_pin = drive_root / BAKES_DIR, Path(inputs_dir or drive_root / INPUTS_DIR), (pin or bake.git("rev-parse", "HEAD")).lower()
    bake.require(max_ships >= 1 and 1 <= tab_index <= tab_count and PIN_RE.fullmatch(tab_pin) and not bakes_root.is_symlink(), "Invalid options")
    if dry_run:
        queue_status(drive_root)
        for jid in _candidates(dirs, tab_index, tab_count):
            kind, info, _, _, targets, _, _ = _inspect(dirs, bakes_root, jid, lease_sec, tab_pin, max_ships)
            print(f"PREVIEW {kind.upper()} {jid}: {f'{len(targets)} ship(s) {sorted(targets)}' if kind == 'ready' else info}")
        return res
    worker_id, gpu = worker_id or f"{socket.gethostname()}-{os.getpid()}-{secrets.token_hex(4)}", gpu or os.environ.get("COLAB_GPU") or "unknown"
    settle = (1.0 if sys.platform == "linux" and str(drive_root).startswith("/content/drive") else 0.0) if settle_sec is None else settle_sec
    bakes_root.mkdir(parents=True, exist_ok=True)
    while res["ships"] < max_ships and (claimed := claim_next(
            drive_root, worker_id, tab_pin, gpu, lease_sec, settle, tab_index, tab_count, max_ships - res["ships"], res["skipped"])):
        jid, claim, spec, targets = claimed
        cp, pend = bake.safe_file(dirs["active"], f"{jid}.claim.json"), bake.safe_file(dirs["pending"], f"{jid}.json")
        out_dir, attempt_dir = bake.safe_file(bakes_root, jid), bake.safe_file(bakes_root, claim["attempt_dir"])
        stop_hb, lost_evt, proc_box, out_log, err, inp = threading.Event(), threading.Event(), [], "", None, (inputs if inputs.is_dir() else None)
        (hb := threading.Thread(target=_beat, args=(dirs, jid, cp, claim, stop_hb, lost_evt, proc_box), daemon=True)).start()
        try:
            if spec is None: spec, targets = validate_spec(claim.get("spec"), expected_id=jid)
            _seed_attempt(bakes_root, jid, attempt_dir, spec, targets, tab_pin, inp)
            print(f"CLAIM {jid} worker={worker_id} tab={tab_index}/{tab_count} targets={len(targets)}", flush=True)
            cmd = _runner_cmd(attempt_dir, spec, tab_pin, inputs)
            out_log = (runner_fn(cmd, spec, attempt_dir) or "") if runner_fn is not None else _run_child(cmd, lost_evt, proc_box)
            if not lost_evt.is_set(): _io_retry(bake.verify, attempt_dir, tab_pin, targets, inp, bake_res=spec["bake_res"], purpose=spec["purpose"])
        except Exception as exc: err = exc
        finally:
            stop_hb.set()
            hb.join()
        with _job_lock(dirs, jid, worker_id, lease_sec, wait_sec=5.0) as held:
            st = claim_state(dirs, jid, cp, worker_id, claim["nonce"], 4) if held else "unknown"
            if lost_evt.is_set() or st == "lost":
                print(f"LOST {jid}: lease lost, discarded attempt", flush=True)
                shutil.rmtree(attempt_dir, ignore_errors=True)
                continue
            try:
                if not held or st != "owned": raise OSError(f"claim {st}")
                if isinstance(err, OSError) and not isinstance(err, FileNotFoundError): raise err
                r = dict(job_id=jid, status=(bucket := "done" if err is None else "failed"), worker_id=worker_id, gpu=gpu, pin=tab_pin)
                if err is None:
                    _publish_safe(attempt_dir, out_dir)
                    r.update(spec, pin=tab_pin, out_dir=f"{BAKES_DIR}/{jid}", targets=targets, completed_utc=utc_now())
                    res["ships"] += len(targets)
                else:
                    saved = []
                    if spec is not None and targets and attempt_dir.is_dir():
                        with contextlib.suppress(*BAD_DATA):
                            _io_retry(bake.verify, attempt_dir, tab_pin, targets, inp, partial=True, bake_res=spec["bake_res"], purpose=spec["purpose"])
                            if (saved := sorted(n for n in targets if (attempt_dir / n / ".done.json").is_file())): _publish_safe(attempt_dir, out_dir)
                    _io_retry(bake.safe_file(dirs["failed"], f"{jid}.log").write_text, f"{out_log}\nERROR: {err}\n", encoding="utf-8")
                    r.update(error=str(err), log=f"failed/{jid}.log", failed_utc=utc_now(), spec=claim.get("spec"),
                             **({"out_dir": f"{BAKES_DIR}/{jid}", "partial_ships": saved} if saved else {}))
                replace_json(bake.safe_file(dirs[bucket], f"{jid}.json"), r)
                for p in (pend, cp): _unlink_safe(p)
                for p in bakes_root.glob(f"{jid}.*.tmp"):
                    if not p.is_symlink(): shutil.rmtree(p, ignore_errors=True)
                res[bucket].append(jid)
                if hasattr(os, "sync"): os.sync()
            except OSError as exc:
                print(f"WARN {jid}: transient error ({exc}), keeping attempt", flush=True)
                res["skipped"][jid] = f"transient error: {exc}"
                if held and st == "owned" and not _is_terminal(dirs, jid): _unlink_safe(cp)
    print(f"SUMMARY done={len(res['done'])} failed={len(res['failed'])} ships={res['ships']} skipped={len(res['skipped'])}")
    return res
def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    for fl in ("--status", "--run", "--dry-run"): p.add_argument(fl, action="store_true")
    for fl, tp, d in (("--drive-root", Path, bake.DRIVE), ("--pin", str.lower, ""), ("--max-ships", int, 5),
                      ("--lease-minutes", int, 90), ("--tab-index", int, 1), ("--tab-count", int, 1)): p.add_argument(fl, type=tp, default=d)
    a = p.parse_args(argv)
    bake.require(a.status != a.run and a.drive_root.is_dir() and a.lease_minutes >= 5, f"Bad queue CLI args: {a.drive_root}")
    if a.status: return queue_status(a.drive_root)
    if (bad := run_loop(a.drive_root, a.pin, a.max_ships, a.lease_minutes * 60, dry_run=a.dry_run, tab_index=a.tab_index, tab_count=a.tab_count)["failed"]):
        sys.exit(f"FAIL {len(bad)} queue job(s) failed: {', '.join(bad)}")
if __name__ == "__main__":
    try: main()
    except (*bake.ERRORS, CalledProcessError, RuntimeError) as exc: sys.exit(f"FAIL {exc}")
