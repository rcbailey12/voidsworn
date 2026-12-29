"""Multi-ship Google Drive queue loop with atomic claims for 1-3 parallel Colab L4 tabs."""
import argparse, contextlib, datetime, json, os, re, secrets, shutil, socket, subprocess, sys, tempfile, threading, time
from pathlib import Path
HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path: sys.path.insert(0, str(HERE))
import colab_bake_runner as bake  # noqa: E402
QUEUE_DIR, BAKES_DIR, INPUTS_DIR, BUCKETS = "voidsworn_queue", "voidsworn_bakes", "voidsworn_inputs", ("pending", "active", "done", "failed")
JOB_RE, PIN_RE, VALID_RES = re.compile(r"^[A-Za-z0-9_-]{1,64}$"), re.compile(r"^[0-9a-f]{40}$"), (1024, 2048, 4096, 8192, 16384)
FACTIONS, FORBIDDEN_DEST = ("all", *bake.FACTIONS, "station"), ("/build/export", "/build/godot", "/godot/app_userdata/voidsworn")
def utc_now(ts=None): return datetime.datetime.fromtimestamp(time.time() if ts is None else ts, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
def _is_dir(path):
    with contextlib.suppress(OSError): return path.is_dir()
    return False
def safe_path(parent, name):
    bake.require(isinstance(name, str) and ".." not in name and not parent.is_symlink(), f"Unsafe path {name!r}")
    return bake.safe_file(parent, name)
def _safe_items(folder, suffix=".json"): return [(p.name[:-len(suffix)], p) for p in sorted(folder.glob("*" + suffix)) if not p.is_symlink() and p.resolve().parent == folder.resolve() and JOB_RE.fullmatch(p.name[:-len(suffix)])]
def detect_drive_root(explicit=None, drive_candidates=None, user_home=None):
    if explicit: fb = Path(explicit)
    else:
        cands = [Path(c) for c in drive_candidates] if drive_candidates is not None else ([bake.DRIVE] if sys.platform == "linux" else []) + [Path(f"{d}:\\My Drive") for d in "DEFGHIJKLMNOPQRSTUVWXYZ"]
        found = next((d for pref in (True, False) for d in cands if _is_dir(d) and (not pref or _is_dir(d / QUEUE_DIR) or _is_dir(d / BAKES_DIR))), None)
        fb = found or (Path(user_home) if user_home is not None else Path(os.environ.get("USERPROFILE") or Path.home())) / "Google Drive/My Drive"
    bake.require(_is_dir(fb), f"Google Drive 'My Drive' not found: {fb}. Pass --drive-root PATH.")
    return fb
def queue_dirs(drive_root):
    bake.require(not (q := Path(drive_root) / QUEUE_DIR).is_symlink(), f"Symlink {q}")
    dirs = {b: q / b for b in BUCKETS}
    for d in dirs.values(): d.mkdir(parents=True, exist_ok=True)
    bake.require(all(not d.is_symlink() and d.resolve().parent == q.resolve() for d in dirs.values()), f"Symlink in {q}")
    return dirs
def validate_spec(spec, expected_id=None):
    bake.require(isinstance(spec, dict), "Job spec must be a JSON object")
    jid, faction, raw = spec.get("job_id"), spec.get("faction", "all"), ",".join(s) if isinstance(s := spec.get("ships", ""), list) and all(isinstance(x, str) for x in s) else s
    bake.require(isinstance(jid, str) and bool(JOB_RE.fullmatch(jid)) and (expected_id is None or jid == expected_id) and faction in FACTIONS and isinstance(raw, str), f"Invalid job spec {jid!r}")
    bake.select(faction, ships := ",".join(s.strip() for s in raw.split(",") if s.strip()))
    purpose, strict, pin, res = spec.get("purpose", "review"), spec.get("strict", True), (spec.get("pin") or "").lower(), spec.get("bake_res")
    bake.require(purpose in ("review", "final") and isinstance(strict, bool) and (pin == "" or bool(PIN_RE.fullmatch(pin))) and (res is None or (isinstance(res, int) and not isinstance(res, bool) and res in VALID_RES and not strict and bool(ships))), "Invalid spec fields")
    return {k: v for k, v in dict(job_id=jid, faction=faction, ships=ships, purpose=purpose, strict=strict, pin=pin, created_utc=spec.get("created_utc") or utc_now(), bake_res=res).items() if v is not None}
def create_exclusive_json(path, data):
    try: fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError: return False
    try:
        with os.fdopen(fd, "wb", buffering=0) as f:
            f.write((json.dumps(data, sort_keys=True, indent=2, allow_nan=False) + "\n").encode("utf-8"))
            os.fsync(f.fileno())
        return True
    except BaseException:
        path.unlink(missing_ok=True)
        raise
def replace_json(path, data):
    for i in range(4):
        try: return bake.atomic_json(path, data)
        except PermissionError:
            if i == 3: raise
            time.sleep(0.02 * (i + 1))
def owns_claim(cp, worker_id, nonce):
    with contextlib.suppress(OSError, ValueError):
        return not cp.is_symlink() and isinstance((c := bake.read(cp)), dict) and c.get("worker_id") == worker_id and c.get("nonce") == nonce
    return False
def _read_claim(path, default_lease, now):
    if path.is_symlink() or not path.exists(): return None, False
    with contextlib.suppress(OSError, ValueError, KeyError): return (d := bake.read(path)), datetime.datetime.fromisoformat(d["heartbeat_utc"].replace("Z", "+00:00")).timestamp() + float(d["lease_sec"]) < now
    with contextlib.suppress(OSError): return {}, path.stat().st_mtime + default_lease < now
    return None, False
def _mk_claim(job_id, worker_id, gpu, lease_sec, spec, **extra): return dict(job_id=job_id, worker_id=worker_id, nonce=secrets.token_hex(12), claimed_utc=(t := utc_now()), heartbeat_utc=t, lease_sec=int(lease_sec), gpu=gpu, spec=spec, **extra)
def _confirm(cp, worker_id, nonce, settle_sec, pend):
    if settle_sec > 0: time.sleep(settle_sec)
    if not owns_claim(cp, worker_id, nonce): return False
    pend.unlink(missing_ok=True)
    return True
def claim_next(drive_root, worker_id, gpu="unknown", lease_sec=5400, settle_sec=0.0):
    dirs, now = queue_dirs(drive_root), time.time()
    for jid, pend in _safe_items(dirs["pending"]):
        if (dirs["done"] / pend.name).exists(): continue
        try: raw_spec = bake.read(pend)
        except FileNotFoundError: continue
        except (OSError, ValueError): raw_spec = None
        cp, claim = safe_path(dirs["active"], f"{jid}.claim.json"), _mk_claim(jid, worker_id, gpu, lease_sec, raw_spec)
        if create_exclusive_json(cp, claim) and _confirm(cp, worker_id, claim["nonce"], settle_sec, pend): return jid, claim
    for jid, cp in _safe_items(dirs["active"], ".claim.json"):
        old, stale = _read_claim(cp, lease_sec, now)
        if old is None or not stale or (dirs["done"] / f"{jid}.json").exists(): continue
        lock = safe_path(dirs["active"], f"{jid}.takeover.lock")
        if not create_exclusive_json(lock, dict(worker_id=worker_id, created_utc=utc_now())):
            with contextlib.suppress(OSError):
                if lock.stat().st_mtime + min(lease_sec, 300) < now: lock.unlink(missing_ok=True)
            continue
        try:
            cur, still = _read_claim(cp, lease_sec, time.time())
            if cur is None or not still or cur != old or (dirs["done"] / f"{jid}.json").exists(): continue
            claim = _mk_claim(jid, worker_id, gpu, lease_sec, cur.get("spec"), taken_over_from=cur.get("worker_id", "unknown"))
            replace_json(cp, claim)
            if _confirm(cp, worker_id, claim["nonce"], settle_sec, dirs["pending"] / f"{jid}.json"): return jid, claim
        finally: lock.unlink(missing_ok=True)
    return None
def _runner_cmd(out_dir, rec, inputs, verify=False):
    flags = [x for fl, k in (("--pin", "pin"), ("--faction", "faction"), ("--ships", "ships"), ("--purpose", "purpose"), ("--bake-res", "bake_res")) if rec.get(k) not in (None, "") for x in (fl, str(rec[k]))]
    return bake.python(HERE / "colab_bake_runner.py", "--out-dir", out_dir, *(["--verify"] if verify else ["--strict"] if rec.get("strict") else []), *flags, *(["--inputs", str(inputs)] if not verify or (inputs and _is_dir(inputs)) else []))
def _default_runner(cmd, _spec, _out_dir):
    proc = subprocess.run(list(map(str, cmd)), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if proc.stdout: print(proc.stdout, end="", flush=True)
    bake.require(proc.returncode == 0, f"colab_bake_runner exited {proc.returncode}\n{proc.stdout[-4000:]}")
    return proc.stdout
def _heartbeat(cp, claim, stop_evt):
    def beat():
        while not stop_evt.wait(max(1.0, min(60.0, float(claim["lease_sec"]) / 6.0))) and owns_claim(cp, claim["worker_id"], claim["nonce"]):
            claim["heartbeat_utc"] = utc_now()
            with contextlib.suppress(OSError): replace_json(cp, claim)
    t = threading.Thread(target=beat, daemon=True)
    t.start()
    return t
def enqueue(drive_root, job_id, faction="all", ships="", purpose="review", strict=True, pin="", bake_res=None):
    dirs, spec = queue_dirs(drive_root), validate_spec(dict(job_id=job_id, faction=faction, ships=ships, purpose=purpose, strict=strict, pin=pin, bake_res=bake_res))
    bake.require(not any((dirs[b] / f"{job_id}{s}").exists() for b, s in (("active", ".claim.json"), ("done", ".json"), ("failed", ".json"))), f"Job {job_id!r} already exists")
    bake.require(create_exclusive_json(dest := safe_path(dirs["pending"], f"{job_id}.json"), spec), f"Job {job_id!r} already pending")
    print(f"ENQUEUED {job_id} -> {dest}")
    return dest
def queue_status(drive_root):
    dirs, now = queue_dirs(drive_root), time.time()
    claims = [(j, _read_claim(cp, 5400, now)) for j, cp in _safe_items(dirs["active"], ".claim.json")]
    st = {**{b: [j for j, _ in _safe_items(dirs[b])] for b in ("pending", "done", "failed")}, "active": [j for j, (d, _) in claims if d is not None], "stale": [j for j, (d, exp) in claims if d is not None and exp]}
    print(f"Drive root: {drive_root}\nQueue: pending={len(st['pending'])} active={len(st['active'])} (stale={len(st['stale'])}) done={len(st['done'])} failed={len(st['failed'])}")
    return st
def pull(drive_root, dest, job_id=None, inputs_dir=None):
    dest, bakes_root = Path(dest), Path(drive_root) / BAKES_DIR
    bake.require(not dest.is_symlink() and not any(b in str(dest.resolve()).replace("\\", "/").lower() for b in FORBIDDEN_DEST), f"Refusing forbidden pull destination: {dest}")
    dirs, inputs = queue_dirs(drive_root), Path(inputs_dir) if inputs_dir else Path(drive_root) / INPUTS_DIR
    for jid in (jobs := [job_id] if job_id else [j for j, _ in _safe_items(dirs["done"])]):
        bake.require(isinstance(jid, str) and bool(JOB_RE.fullmatch(jid)), f"Unsafe job_id {jid!r}")
        dest.mkdir(parents=True, exist_ok=True)
        rec, src = bake.read(safe_path(dirs["done"], f"{jid}.json")), safe_path(bakes_root, jid)
        bake.require(_is_dir(src) and all(not p.is_symlink() and p.resolve().is_relative_to(src.resolve()) for p in src.rglob("*")), f"Invalid bake folder {src}")
        with tempfile.TemporaryDirectory(dir=dest, prefix=f".{jid}-", suffix=".tmp") as tmp:
            shutil.copytree(src, tmp, dirs_exist_ok=True, ignore=shutil.ignore_patterns("*.tmp"))
            _default_runner(_runner_cmd(tmp, rec, inputs, verify=True), rec, Path(tmp))
            bake.publish(Path(tmp), safe_path(dest, jid))
        print(f"PULLED {jid} -> {dest / jid}")
    return jobs
def run_loop(drive_root, pin="", max_ships=5, lease_sec=5400, worker_id=None, gpu=None, settle_sec=None, runner_fn=None, inputs_dir=None, dry_run=False):
    drive_root, dirs, res = Path(drive_root), queue_dirs(drive_root), dict(done=[], failed=[], ships=0)
    if dry_run:
        queue_status(drive_root)
        return res
    worker_id, gpu, settle = worker_id or f"{socket.gethostname()}-{os.getpid()}-{secrets.token_hex(4)}", gpu or os.environ.get("COLAB_GPU") or "unknown", (1.0 if sys.platform == "linux" and str(drive_root).startswith("/content/drive") else 0.0) if settle_sec is None else settle_sec
    bakes_root, inputs, runner = drive_root / BAKES_DIR, Path(inputs_dir) if inputs_dir else drive_root / INPUTS_DIR, runner_fn or _default_runner
    bake.require(not bakes_root.is_symlink(), f"Symlink {bakes_root}")
    bakes_root.mkdir(parents=True, exist_ok=True)
    while res["ships"] < max_ships and (claimed := claim_next(drive_root, worker_id, gpu, lease_sec, settle)):
        jid, claim = claimed
        cp, stop_hb, out_log, err = safe_path(dirs["active"], f"{jid}.claim.json"), threading.Event(), "", None
        hb = _heartbeat(cp, claim, stop_hb)
        try:
            spec = validate_spec(claim.get("spec"), expected_id=jid)
            jpin = spec["pin"] or pin or bake.git("rev-parse", "HEAD")
            bake.require(bool(PIN_RE.fullmatch(jpin)) and (not pin or not spec["pin"] or spec["pin"] == pin), f"Pin mismatch for {jid}")
            targets, out_dir = bake.select(spec["faction"], spec["ships"]), safe_path(bakes_root, jid)
            print(f"CLAIM {jid} worker={worker_id} targets={len(targets)}", flush=True)
            out_log = runner(_runner_cmd(out_dir, {**spec, "pin": jpin}, inputs), spec, out_dir) or ""
            bake.verify(out_dir, jpin, targets, inputs if _is_dir(inputs) else None, bake_res=spec.get("bake_res"), purpose=spec["purpose"])
        except Exception as exc: err = exc
        finally:
            stop_hb.set()
            hb.join(timeout=5)
        if not owns_claim(cp, worker_id, claim["nonce"]): continue
        bucket = "done" if err is None else "failed"
        if err is None:
            rec = dict(job_id=jid, status="done", worker_id=worker_id, gpu=gpu, pin=jpin, faction=spec["faction"], ships=spec["ships"], purpose=spec["purpose"], out_dir=f"{BAKES_DIR}/{jid}", targets=targets, completed_utc=utc_now(), **({"bake_res": spec["bake_res"]} if spec.get("bake_res") is not None else {}))
            res["ships"] += len(targets)
        else:
            safe_path(dirs["failed"], f"{jid}.log").write_text(f"{out_log}\nERROR: {err}\n", encoding="utf-8")
            rec = dict(job_id=jid, status="failed", worker_id=worker_id, gpu=gpu, error=str(err), log=f"failed/{jid}.log", failed_utc=utc_now(), spec=claim.get("spec"))
            print(f"FAIL {jid}: {err}", flush=True)
        replace_json(safe_path(dirs[bucket], f"{jid}.json"), rec)
        res[bucket].append(jid)
        cp.unlink(missing_ok=True)
        if hasattr(os, "sync"): os.sync()
    return res
def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    m = p.add_mutually_exclusive_group(required=True)
    for fl in ("--status", "--enqueue", "--pull", "--run"): m.add_argument(fl, action="store_true")
    for fl, kw in (("--drive-root", dict(type=Path)), ("--job-id", dict(default="")), ("--faction", dict(choices=FACTIONS, default="all")), ("--ships", dict(default="")), ("--purpose", dict(choices=("review", "final"), default="review")), ("--strict", dict(action=argparse.BooleanOptionalAction, default=True)), ("--pin", dict(default="", type=str.lower)),
                   ("--bake-res", dict(type=int, choices=VALID_RES)), ("--inputs", dict(type=Path)), ("--dest", dict(type=Path, default=Path.home() / "Downloads/voidsworn_bakes_pulled")), ("--max-ships", dict(type=int, default=5)), ("--lease-minutes", dict(type=int, default=90)), ("--worker-id", {}), ("--dry-run", dict(action="store_true"))): p.add_argument(fl, **kw)
    a = p.parse_args(argv)
    root = detect_drive_root(a.drive_root)
    if a.status: queue_status(root)
    elif a.enqueue: enqueue(root, a.job_id or f"{a.faction}-{datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S')}", a.faction, a.ships, a.purpose, a.strict, a.pin, a.bake_res)
    elif a.pull: pull(root, a.dest, a.job_id or None, a.inputs)
    else: run_loop(root, pin=a.pin, max_ships=a.max_ships, lease_sec=a.lease_minutes * 60, worker_id=a.worker_id, inputs_dir=a.inputs, dry_run=a.dry_run)
if __name__ == "__main__":
    try: main()
    except (*bake.ERRORS, subprocess.CalledProcessError, RuntimeError) as exc: sys.exit(f"FAIL {exc}")
