"""Multi-ship Google Drive queue loop with atomic claims for 1-3 parallel Colab L4 tabs."""
import argparse, json, os, re, secrets, shutil, socket, subprocess, sys, tempfile, threading, time
from datetime import datetime, timezone
from pathlib import Path
HERE = Path(__file__).resolve().parent; (sys.path.insert(0, str(HERE)) if str(HERE) not in sys.path else None)
import colab_bake_runner as bake  # noqa: E402
QUEUE_DIR, BAKES_DIR, INPUTS_DIR, BUCKETS = "voidsworn_queue", "voidsworn_bakes", "voidsworn_inputs", ("pending", "active", "done", "failed")
JOB_RE, PIN_RE, VALID_RES = re.compile(r"^[A-Za-z0-9_-]{1,64}$"), re.compile(r"^[0-9a-f]{40}$"), (1024, 2048, 4096, 8192, 16384)
FACTIONS, FORBIDDEN_DEST = ("all", *bake.FACTIONS, "station"), ("/build/export", "/build/godot", "/godot/app_userdata/voidsworn")
utc_now = lambda ts=None: datetime.fromtimestamp(time.time() if ts is None else ts, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
parse_utc = lambda t: datetime.fromisoformat(t.replace("Z", "+00:00")).timestamp()
is_expired = lambda c, now=None: parse_utc(c["heartbeat_utc"]) + float(c["lease_sec"]) < (time.time() if now is None else now)
_mk_claim = lambda jid, wid, gpu, ls, spec, **ex: dict(job_id=jid, worker_id=wid, nonce=secrets.token_hex(12), claimed_utc=(t := utc_now()), heartbeat_utc=t, lease_sec=int(ls), gpu=gpu, spec=spec, **ex)
def _try(fn, default=None):
    try: return fn()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError): return default
_is_dir = lambda p: bool(_try(p.is_dir, False))
safe_job_id = lambda jid: (bake.require(isinstance(jid, str) and bool(JOB_RE.fullmatch(jid)), f"Unsafe job_id {jid!r}"), jid)[1]
def safe_path(parent, name):
    bake.require(isinstance(name, str) and name and not any(c in name for c in ("/", "\\", ":", "\x00")) and ".." not in name and not name.startswith("."), f"Unsafe path {name!r}")
    p = parent / name; bake.require(not parent.is_symlink() and not p.is_symlink() and p.resolve().parent == parent.resolve(), f"Unsafe link at {p}"); return p
_safe_items = lambda folder, sfx=".json": [(p.name[:-len(sfx)], p) for p in sorted(folder.glob("*" + sfx)) if not p.is_symlink() and p.resolve().parent == folder.resolve() and JOB_RE.fullmatch(p.name[:-len(sfx)])]
def detect_drive_root(explicit=None, drive_candidates=None, user_home=None):
    if explicit: p = Path(explicit); bake.require(_is_dir(p), f"Drive root not found: {p}"); return p
    cands = [Path(c) for c in drive_candidates] if drive_candidates is not None else ([Path("/content/drive/MyDrive")] if sys.platform == "linux" else []) + [Path(f"{d}:\\My Drive") for d in "DEFGHIJKLMNOPQRSTUVWXYZ"]
    fb = next((d for pred in (lambda x: _is_dir(x) and (_is_dir(x / QUEUE_DIR) or _is_dir(x / BAKES_DIR)), _is_dir) for d in cands if pred(d)), None) or (Path(user_home) if user_home is not None else Path(os.environ.get("USERPROFILE") or Path.home())) / "Google Drive" / "My Drive"
    bake.require(_is_dir(fb), "Google Drive 'My Drive' not found. Pass --drive-root PATH."); return fb
def queue_dirs(drive_root):
    q = Path(drive_root) / QUEUE_DIR; bake.require(not q.is_symlink(), f"Symlink {q}"); q.mkdir(parents=True, exist_ok=True); dirs = {b: q / b for b in BUCKETS}
    for d in dirs.values(): d.mkdir(exist_ok=True); bake.require(not d.is_symlink() and d.resolve().parent == q.resolve(), f"Symlink {d}")
    return dirs
def validate_spec(spec, expected_id=None):
    bake.require(isinstance(spec, dict), "Job spec must be a JSON object"); jid, faction, raw = safe_job_id(spec.get("job_id")), spec.get("faction", "all"), spec.get("ships", "")
    if isinstance(raw, list): bake.require(all(isinstance(s, str) for s in raw), "ships must be strings"); raw = ",".join(raw)
    bake.require((expected_id is None or jid == expected_id) and faction in FACTIONS and isinstance(raw, str), f"Invalid spec {jid!r}")
    ships = ",".join(s.strip() for s in raw.split(",") if s.strip()); bake.select(faction, ships); purpose, strict, pin, res = spec.get("purpose", "review"), spec.get("strict", True), (spec.get("pin") or "").lower(), spec.get("bake_res")
    bake.require(purpose in ("review", "final") and isinstance(strict, bool) and (pin == "" or bool(PIN_RE.fullmatch(pin))) and (res is None or (isinstance(res, int) and not isinstance(res, bool) and res in VALID_RES and not strict and bool(ships))), "Invalid spec fields")
    return {k: v for k, v in dict(job_id=jid, faction=faction, ships=ships, purpose=purpose, strict=strict, pin=pin, created_utc=spec.get("created_utc") or utc_now(), bake_res=res).items() if v is not None}
def create_exclusive_json(path, data):
    payload = (json.dumps(data, sort_keys=True, indent=2, allow_nan=False) + "\n").encode("utf-8")
    try: fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError: return False
    try:
        with os.fdopen(fd, "wb") as f: f.write(payload); f.flush(); os.fsync(f.fileno())
    except BaseException: path.unlink(missing_ok=True); raise
    return True
def replace_json(path, data):
    for i in range(4):
        try: bake.atomic_json(path, data); return
        except PermissionError: (time.sleep(0.02 * (i + 1)) if i < 3 else (_ for _ in ()).throw(PermissionError(path)))
owns_claim = lambda cp, wid, nonce: isinstance(c := _try(lambda: None if cp.is_symlink() else bake.read(cp)), dict) and c.get("worker_id") == wid and c.get("nonce") == nonce
def _read_claim(path, default_lease, now):
    if path.is_symlink() or not path.exists(): return None, False
    d, mstale = _try(lambda: bake.read(path)), bool(_try(lambda: path.stat().st_mtime + default_lease < now, False))
    return (_try(lambda: (d, is_expired(d, now)), ({}, mstale)) if isinstance(d, dict) else (({}, mstale) if path.exists() else (None, False)))
_confirm = lambda cp, wid, nonce, s, pend: ((time.sleep(s) if s > 0 else None), owns_claim(cp, wid, nonce) and (pend.unlink(missing_ok=True) or True))[1]
def claim_next(drive_root, worker_id, gpu="unknown", lease_sec=5400, settle_sec=0.0):
    dirs, now = queue_dirs(drive_root), time.time()
    for jid, p in _safe_items(dirs["pending"]):
        if (dirs["done"] / p.name).exists(): continue
        try: raw_spec, perr = bake.read(p), None
        except FileNotFoundError: continue
        except (OSError, ValueError) as exc: raw_spec, perr = None, f"Invalid pending JSON: {exc}"
        cp, claim = safe_path(dirs["active"], f"{jid}.claim.json"), _mk_claim(jid, worker_id, gpu, lease_sec, raw_spec)
        if create_exclusive_json(cp, claim) and _confirm(cp, worker_id, claim["nonce"], settle_sec, p): return jid, claim, perr
    for jid, cp in _safe_items(dirs["active"], ".claim.json"):
        old, stale = _read_claim(cp, lease_sec, now)
        if old is None or not stale or (dirs["done"] / f"{jid}.json").exists(): continue
        lock = safe_path(dirs["active"], f"{jid}.takeover.lock")
        if not create_exclusive_json(lock, dict(worker_id=worker_id, created_utc=utc_now())):
            _try(lambda: lock.unlink(missing_ok=True) if lock.stat().st_mtime + min(lease_sec, 300) < now else None); continue
        try:
            cur, still = _read_claim(cp, lease_sec, time.time())
            if cur is None or not still or cur != old or (dirs["done"] / f"{jid}.json").exists(): continue
            pend = dirs["pending"] / f"{jid}.json"; spec = cur.get("spec") or (_try(lambda: bake.read(pend)) if pend.is_file() and not pend.is_symlink() else None)
            claim = _mk_claim(jid, worker_id, gpu, lease_sec, spec, taken_over_from=cur.get("worker_id", "unknown")); replace_json(cp, claim)
            if _confirm(cp, worker_id, claim["nonce"], settle_sec, pend): return jid, claim, None
        finally: lock.unlink(missing_ok=True)
    return None
def _default_runner(cmd, _spec, _out_dir):
    lines = []
    with subprocess.Popen(list(map(str, cmd)), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace") as ch:
        [lines.append(l) or print(l, end="", flush=True) for l in ch.stdout]; rc = ch.wait()
    text = "".join(lines); bake.require(rc == 0, f"colab_bake_runner exited {rc}\n{text[-4000:]}"); return text
def _heartbeat(cp, claim, stop_evt):
    def beat():
        while not stop_evt.wait(max(1.0, min(60.0, float(claim["lease_sec"]) / 6.0))) and owns_claim(cp, claim["worker_id"], claim["nonce"]):
            claim["heartbeat_utc"] = utc_now(); _try(lambda: replace_json(cp, claim))
    t = threading.Thread(target=beat, daemon=True); t.start(); return t
def enqueue(drive_root, job_id, faction="all", ships="", purpose="review", strict=True, pin="", bake_res=None):
    dirs, spec = queue_dirs(drive_root), validate_spec(dict(job_id=job_id, faction=faction, ships=ships, purpose=purpose, strict=strict, pin=pin, bake_res=bake_res))
    bake.require(not any(p.exists() for p in (dirs["pending"] / f"{job_id}.json", dirs["active"] / f"{job_id}.claim.json", dirs["done"] / f"{job_id}.json", dirs["failed"] / f"{job_id}.json")), f"Job {job_id!r} already exists")
    dest = safe_path(dirs["pending"], f"{job_id}.json"); bake.require(create_exclusive_json(dest, spec), f"Job {job_id!r} already pending"); print(f"ENQUEUED {job_id} -> {dest}"); return dest
def queue_status(drive_root):
    dirs, now = queue_dirs(drive_root), time.time(); pending, done, failed = ([j for j, _ in _safe_items(dirs[b])] for b in ("pending", "done", "failed"))
    act = [(j, st[1]) for j, cp in _safe_items(dirs["active"], ".claim.json") if (st := _read_claim(cp, 5400, now))[0] is not None]
    active, stale = [j for j, _ in act], [j for j, s in act if s]; print(f"Drive root: {drive_root}\nQueue: pending={len(pending)} active={len(active)} (stale={len(stale)}) done={len(done)} failed={len(failed)}"); return dict(pending=pending, active=active, stale=stale, done=done, failed=failed)
def _verify_cli(folder, rec, inputs):
    cmd = [sys.executable, "-B", str(HERE / "colab_bake_runner.py"), "--verify", "--out-dir", str(folder), *[x for fl, k in (("--pin", "pin"), ("--faction", "faction"), ("--ships", "ships"), ("--purpose", "purpose")) if rec.get(k) for x in (fl, str(rec[k]))], *(["--bake-res", str(rec["bake_res"])] if rec.get("bake_res") is not None else []), *(["--inputs", str(inputs)] if inputs and _is_dir(inputs) else [])]
    proc = subprocess.run(cmd, capture_output=True, text=True); bake.require(proc.returncode == 0, f"Verify failed for {folder.name}: {(proc.stdout + proc.stderr).strip()}")
def _copy_safe(src, dst):
    for p in src.iterdir():
        if p.name.endswith(".tmp"): continue
        bake.require(not p.is_symlink() and p.resolve().parent == src.resolve(), f"Link at {p}")
        (_copy_safe(p, (sub := safe_path(dst, p.name), sub.mkdir(), sub)[2]) if p.is_dir() else (bake.require(p.is_file(), f"Not a file: {p}"), shutil.copyfile(p, dst / p.name)))
def pull(drive_root, dest, job_id=None, inputs_dir=None):
    dest = Path(dest); bake.require(not dest.is_symlink() and not any(b in str(dest.resolve()).replace("\\", "/").lower() for b in FORBIDDEN_DEST), f"Refusing forbidden pull destination: {dest}")
    dirs, bakes_root = queue_dirs(drive_root), Path(drive_root) / BAKES_DIR; bake.require(_is_dir(bakes_root) and not bakes_root.is_symlink(), f"Missing bakes folder {bakes_root}")
    inputs, jobs, pulled = (Path(inputs_dir) if inputs_dir else Path(drive_root) / INPUTS_DIR), ([safe_job_id(job_id)] if job_id else [j for j, _ in _safe_items(dirs["done"])]), []; dest.mkdir(parents=True, exist_ok=True)
    for jid in jobs:
        rec, src = bake.read(safe_path(dirs["done"], f"{jid}.json")), safe_path(bakes_root, jid); bake.require(_is_dir(src), f"Missing bake folder {src}"); _verify_cli(src, rec, inputs)
        with tempfile.TemporaryDirectory(dir=dest, prefix=f".{jid}-", suffix=".tmp") as tmp: stage = Path(tmp); _copy_safe(src, stage); _verify_cli(stage, rec, inputs); bake.publish(stage, safe_path(dest, jid))
        print(f"PULLED {jid} -> {dest / jid}"); pulled.append(jid)
    return pulled
def run_loop(drive_root, pin="", max_ships=5, lease_sec=5400, worker_id=None, gpu=None, settle_sec=None, runner_fn=None, inputs_dir=None, dry_run=False):
    drive_root, dirs = Path(drive_root), queue_dirs(drive_root)
    if dry_run: st = queue_status(drive_root); print(f"DRY-RUN max_ships={max_ships} lease_sec={lease_sec} pin={pin or 'HEAD'} claimable={len(st['pending']) + len(st['stale'])}"); return dict(done=[], failed=[], ships=0)
    worker_id = worker_id or f"{socket.gethostname()}-{os.getpid()}-{secrets.token_hex(4)}"
    gpu = gpu if gpu is not None else ((_try(lambda: subprocess.check_output(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], text=True).strip()) if sys.platform == "linux" and _is_dir(Path("/content/drive/MyDrive")) else None) or "unknown")
    settle_sec = (1.0 if sys.platform == "linux" and str(drive_root).startswith("/content/drive") else 0.0) if settle_sec is None else settle_sec
    bakes_root, inputs, runner, res = drive_root / BAKES_DIR, (Path(inputs_dir) if inputs_dir else drive_root / INPUTS_DIR), runner_fn or _default_runner, dict(done=[], failed=[], ships=0)
    bake.require(not bakes_root.is_symlink(), f"Symlink {bakes_root}"); bakes_root.mkdir(parents=True, exist_ok=True)
    while res["ships"] < max_ships and (claimed := claim_next(drive_root, worker_id, gpu=gpu, lease_sec=lease_sec, settle_sec=settle_sec)) is not None:
        jid, claim, perr = claimed; cp, stop_hb, out_log, err = safe_path(dirs["active"], f"{jid}.claim.json"), threading.Event(), "", None; hb = _heartbeat(cp, claim, stop_hb)
        try:
            bake.require(perr is None, perr or ""); spec = validate_spec(claim.get("spec"), expected_id=jid); jpin = spec["pin"] or pin or bake.git("rev-parse", "HEAD")
            bake.require(bool(PIN_RE.fullmatch(jpin)) and (not pin or not spec["pin"] or spec["pin"] == pin), f"Pin mismatch for {jid}")
            targets, out_dir = bake.select(spec["faction"], spec["ships"]), safe_path(bakes_root, jid)
            cmd = [sys.executable, "-B", "-u", str(HERE / "colab_bake_runner.py"), "--pin", jpin, "--out-dir", str(out_dir), "--inputs", str(inputs), "--faction", spec["faction"], "--purpose", spec["purpose"], *(["--strict"] if spec["strict"] else []), *(["--ships", spec["ships"]] if spec["ships"] else []), *(["--bake-res", str(spec["bake_res"])] if spec.get("bake_res") is not None else [])]
            print(f"CLAIM {jid} worker={worker_id} targets={len(targets)}", flush=True); out_log = runner(cmd, spec, out_dir) or ""
            bake.verify(out_dir, pin=jpin, targets=targets, inputs=inputs if _is_dir(inputs) else None, bake_res=spec.get("bake_res"), purpose=spec["purpose"])
        except Exception as exc: err = exc
        finally: stop_hb.set(); hb.join(timeout=5)
        if not owns_claim(cp, worker_id, claim["nonce"]): continue
        if err is None:
            rec = {k: v for k, v in dict(job_id=jid, status="done", worker_id=worker_id, gpu=gpu, pin=jpin, faction=spec["faction"], ships=spec["ships"], purpose=spec["purpose"], out_dir=f"{BAKES_DIR}/{jid}", targets=targets, completed_utc=utc_now(), bake_res=spec.get("bake_res")).items() if v is not None}
            replace_json(safe_path(dirs["done"], f"{jid}.json"), rec); cp.unlink(missing_ok=True); (os.sync() if hasattr(os, "sync") else None); res["done"].append(jid); res["ships"] += len(targets)
        else:
            safe_path(dirs["failed"], f"{jid}.log").write_text(f"{out_log}\nERROR: {err}\n", encoding="utf-8")
            replace_json(safe_path(dirs["failed"], f"{jid}.json"), dict(job_id=jid, status="failed", worker_id=worker_id, gpu=gpu, error=str(err), log=f"failed/{jid}.log", failed_utc=utc_now(), spec=claim.get("spec")))
            cp.unlink(missing_ok=True); res["failed"].append(jid); print(f"FAIL {jid}: {err}", flush=True)
    return res
def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__); m = p.add_mutually_exclusive_group(required=True)
    [m.add_argument(fl, action="store_true") for fl in ("--status", "--enqueue", "--pull", "--run")]
    [p.add_argument(fl, **kw) for fl, kw in (("--drive-root", dict(type=Path)), ("--job-id", dict(default="")), ("--faction", dict(choices=FACTIONS, default="all")), ("--ships", dict(default="")), ("--purpose", dict(choices=("review", "final"), default="review")), ("--strict", dict(action=argparse.BooleanOptionalAction, default=True)), ("--pin", dict(default="", type=str.lower)), ("--bake-res", dict(type=int, choices=VALID_RES)), ("--dest", dict(type=Path, default=Path.home() / "Downloads" / "voidsworn_bakes_pulled")), ("--inputs", dict(type=Path)), ("--max-ships", dict(type=int, default=5)), ("--lease-minutes", dict(type=int, default=90)), ("--lease-sec", dict(type=int)), ("--worker-id", {}), ("--dry-run", dict(action="store_true")))]
    a = p.parse_args(argv); root = detect_drive_root(a.drive_root)
    (queue_status(root) if a.status else enqueue(root, a.job_id or f"{a.faction}-{datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S')}", a.faction, a.ships, a.purpose, a.strict, a.pin, a.bake_res) if a.enqueue else pull(root, a.dest, a.job_id or None, a.inputs) if a.pull else run_loop(root, pin=a.pin, max_ships=a.max_ships, lease_sec=a.lease_sec if a.lease_sec is not None else a.lease_minutes * 60, worker_id=a.worker_id, inputs_dir=a.inputs, dry_run=a.dry_run))
if __name__ == "__main__":
    try: main()
    except (*bake.ERRORS, subprocess.CalledProcessError, RuntimeError) as exc: sys.exit(f"FAIL {exc}")
