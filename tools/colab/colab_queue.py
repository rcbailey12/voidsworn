"""Multi-ship Google Drive queue loop with atomic claims for 1-3 parallel Colab L4 tabs."""
import argparse
import contextlib
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import stat
from subprocess import CalledProcessError, PIPE, Popen, STDOUT
import sys
import tempfile
import threading
import time

if str(d := Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(d))
import colab_bake_runner as bake  # noqa: E402

_ORIG_ATOMIC_JSON = bake.atomic_json
_EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()

QUEUE_DIR = "voidsworn_queue"
BAKES_DIR = "voidsworn_bakes"
INPUTS_DIR = "voidsworn_inputs"
BUCKETS = ("pending", "active", "done", "failed")
JOB_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
PIN_RE = re.compile(r"^[0-9a-f]{40}$")
VALID_RES = (1024, 2048, 4096, 8192, 16384)
BAD_DATA = tuple(e for e in bake.ERRORS if e is not OSError) + (FileNotFoundError,)
_SUBPROC_IO_RE = re.compile(r"\[Errno (?:5|11|16|107|116)\]|Cannot read pinned inputs .*\[Errno 2\]")


def utc_now(ts=None):
    t = time.time() if ts is None else ts
    return datetime.datetime.fromtimestamp(t, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _is_io_error(exc, include_not_found=False):
    """Return True if exc is (or wraps via __cause__/__context__) a transient Drive OSError."""
    seen, wrapped = set(), False
    while exc is not None and id(exc) not in seen:
        seen.add(id(exc))
        if isinstance(exc, OSError):
            if isinstance(exc, FileExistsError):
                return False
            return include_not_found or wrapped or not isinstance(exc, FileNotFoundError)
        exc, wrapped = exc.__cause__ or exc.__context__, True
    return False


def _io_retry(fn, *args, retry_not_found=False, before_attempt=None, **kw):
    for wait in (0.02, 0.04, 0.06, 0):
        if before_attempt is not None:
            before_attempt()
        try:
            return fn(*args, **kw)
        except Exception as exc:
            if not wait or not _is_io_error(exc, include_not_found=retry_not_found):
                raise
            time.sleep(wait)


class _LeaseLost(Exception):
    """Internal signal that lease ownership expired or moved to another worker."""


def _is_empty_decode(exc):
    return isinstance(exc, json.JSONDecodeError) and not exc.doc.strip()


def _is_missing_stat_error(exc, ship_dir=None, doc=None):
    """Return True if colab_bake_runner turned a transient stat/ENOENT miss into a ValueError."""
    if not isinstance(exc, ValueError):
        return False
    msg = str(exc)
    if msg.startswith("Unexpected directory "):
        return not Path(msg[len("Unexpected directory "):]).is_dir()
    if "Unexpected or missing run files" in msg:
        return True
    if msg.startswith("Missing or empty files in "):
        if ship_dir is not None and isinstance(doc, dict) and isinstance(doc.get("sha256"), dict):
            try:
                entries = set(_list_dir_retry(ship_dir, fail_closed=True))
            except OSError:
                return True
            for fname, expected_sha in doc["sha256"].items():
                if expected_sha == _EMPTY_SHA256:
                    continue
                if fname not in entries:
                    return False
                try:
                    st = _io_retry(os.lstat, ship_dir / fname, retry_not_found=True)
                except FileNotFoundError:
                    return False
                except OSError:
                    return True
                if st.st_size <= 0:
                    return False
        return True
    return False


def _verify_retry(fn, *args, retry_all_errors=False, retry_decode=False, **kw):
    """Retry read-only verify/checkpoint calls across transient Drive OSError, ENOENT, or stat-miss ValueErrors."""
    for wait in (0.02, 0.04, 0.06, 0):
        try:
            return fn(*args, **kw)
        except Exception as exc:
            if retry_all_errors:
                transient = isinstance(exc, bake.ERRORS)
            else:
                transient = (
                    _is_io_error(exc, include_not_found=True)
                    or _is_missing_stat_error(exc)
                    or (retry_decode and isinstance(exc, json.JSONDecodeError))
                )
            if not wait or not transient:
                raise
            time.sleep(wait)


def _atomic_bytes_checked(path, payload, before_replace=None):
    """Write payload to a temp file, fsync, recheck ownership, and atomically rename into place."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, suffix=".tmp") as f:
            tmp = Path(f.name)
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        if before_replace is not None:
            before_replace()
        os.replace(tmp, path)
        tmp = None
    finally:
        if tmp:
            tmp.unlink(missing_ok=True)


def _atomic_json_checked(path, value, before_replace=None):
    payload = (json.dumps(value, sort_keys=True, indent=2, allow_nan=False) + "\n").encode()
    _atomic_bytes_checked(path, payload, before_replace=before_replace)


def replace_json(path, data, retry_not_found=False, before_attempt=None):
    if before_attempt is not None and bake.atomic_json is _ORIG_ATOMIC_JSON:
        return _io_retry(
            _atomic_json_checked, path, data, before_attempt,
            retry_not_found=retry_not_found, before_attempt=before_attempt,
        )
    return _io_retry(bake.atomic_json, path, data, retry_not_found=retry_not_found, before_attempt=before_attempt)


def _unlink_safe(path):
    with contextlib.suppress(OSError):
        _io_retry(path.unlink, missing_ok=True)


def _safe_items(folder, suffix=".json"):
    items = []
    for path in sorted(folder.glob("*" + suffix)):
        name = path.name[:-len(suffix)]
        if not path.is_symlink() and path.resolve().parent == folder.resolve() and JOB_RE.fullmatch(name):
            items.append((name, path))
    return items


def queue_dirs(drive_root):
    q = Path(drive_root) / QUEUE_DIR
    bake.require(not q.is_symlink(), f"Symlink {q}")
    dirs = {b: q / b for b in BUCKETS}
    for folder in dirs.values():
        _io_retry(folder.mkdir, parents=True, exist_ok=True)
    bake.require(all(not d.is_symlink() and d.resolve().parent == q.resolve() for d in dirs.values()), f"Symlink in {q}")
    return dirs


def _is_terminal(dirs, jid):
    return (dirs["done"] / f"{jid}.json").exists() or (dirs["failed"] / f"{jid}.json").exists()


def _candidates(dirs, idx=1, cnt=1):
    ids = sorted({j for j, _ in _safe_items(dirs["pending"])} | {j for j, _ in _safe_items(dirs["active"], ".claim.json")})
    out = []
    for jid in ids:
        if _is_terminal(dirs, jid):
            continue
        if cnt == 1 or int.from_bytes(hashlib.sha256(jid.encode()).digest()[:4], "big") % cnt == idx - 1:
            out.append(jid)
    return out


def _parse_spec_fields(spec, expected_id=None):
    """Validate job spec fields and pin syntax before recipe lookup via bake.select()."""
    bake.require(isinstance(spec, dict), "Job spec must be a JSON object")
    jid = spec.get("job_id")
    fac = spec.get("faction", "all")
    raw = spec.get("ships", "")
    pur = spec.get("purpose", "review")
    strict = spec.get("strict", True)
    res = spec.get("bake_res")
    raw_pin = spec.get("pin")
    pin = "" if raw_pin is None else (raw_pin.lower() if isinstance(raw_pin, str) else "?")
    bake.require(isinstance(jid, str) and JOB_RE.fullmatch(jid) and (expected_id is None or jid == expected_id), f"Invalid job_id {jid!r}")
    bake.require(isinstance(fac, str) and isinstance(raw, str) and pur in ("review", "final") and isinstance(strict, bool), "Invalid spec")
    ships = ",".join(s.strip() for s in raw.split(",") if s.strip())
    bake.require(not pin or PIN_RE.fullmatch(pin), f"Invalid pin {pin!r}")
    bake.require(res is None or (type(res) is int and res in VALID_RES and not strict and ships), f"Invalid bake_res {res!r}")
    return dict(job_id=jid, faction=fac, ships=ships, purpose=pur, strict=strict, pin=pin, bake_res=res)


def validate_spec(spec, expected_id=None):
    clean = _parse_spec_fields(spec, expected_id=expected_id)
    return clean, bake.select(clean["faction"], clean["ships"])


def create_exclusive_json(path, data):
    started = time.monotonic()
    try:
        fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        return False
    try:
        with os.fdopen(fd, "wb", buffering=0) as f:
            f.write((json.dumps(data, sort_keys=True, indent=2, allow_nan=False) + "\n").encode())
            os.fsync(f.fileno())
        return True
    except BaseException:
        if time.monotonic() - started < 60.0 and not path.is_symlink():
            try:
                cur = bake.read(path)
            except ValueError:
                _unlink_safe(path)
            except OSError:
                pass
            else:
                if (
                    isinstance(cur, dict)
                    and cur.get("worker_id") == data.get("worker_id")
                    and cur.get("nonce") == data.get("nonce")
                ):
                    _unlink_safe(path)
        raise


def claim_state(dirs, jid, cp, worker_id, nonce, retries=1):
    """Return 'owned', 'lost' (only on terminal receipt or another worker's claim), or 'unknown'."""
    for i in range(retries):
        try:
            if _is_terminal(dirs, jid):
                return "lost"
            if cp.is_symlink():
                return "unknown"
            cur = bake.read(cp)
        except (OSError, ValueError):
            if i + 1 >= retries:
                return "unknown"
            time.sleep(0.02 * (i + 1))
        else:
            if isinstance(cur, dict) and cur.get("worker_id") == worker_id and cur.get("nonce") == nonce:
                return "owned"
            if isinstance(cur, dict) and cur.get("worker_id") and cur.get("nonce"):
                return "lost"
            return "unknown"


def _iso_ts(val):
    return datetime.datetime.fromisoformat(val).timestamp()


def _hb_path(dirs, jid, nonce):
    return _io_retry(bake.safe_file, dirs["active"], f"{jid}.hb.{nonce}.json")


def _hb_is_fresh(hb, lease, now, worker_id=None, nonce=None):
    """Return True if hb has fresh mtime or readable heartbeat_utc within lease, or uncertain Drive I/O."""
    try:
        st = _io_retry(os.lstat, hb, retry_not_found=True)
    except FileNotFoundError:
        return False
    except OSError:
        return True
    if stat.S_ISLNK(st.st_mode):
        return True
    if st.st_mtime + lease >= now:
        return True
    try:
        hdoc = _io_retry(bake.read, hb, retry_not_found=True)
        if isinstance(hdoc, dict):
            if worker_id is not None and hdoc.get("worker_id") != worker_id:
                return False
            if nonce is not None and hdoc.get("nonce") != nonce:
                return False
            return _iso_ts(hdoc["heartbeat_utc"]) + lease >= now
    except FileNotFoundError:
        return False
    except OSError:
        return True
    except (ValueError, KeyError, TypeError):
        return False
    return False


def _any_fresh_hb(dirs, jid, lease, now):
    """Return True if any per-owner heartbeat file for jid looks fresh or unreadable on Drive."""
    try:
        names = sorted(_io_retry(os.listdir, dirs["active"], retry_not_found=True))
    except OSError:
        return True
    prefix = f"{jid}.hb."
    for name in names:
        if name.startswith(prefix) and name.endswith(".json"):
            if _hb_is_fresh(dirs["active"] / name, lease, now):
                return True
    return False


def _read_claim(dirs, jid, path, default_lease, now):
    if path.is_symlink():
        return None, False
    try:
        st_cp = os.lstat(path)
    except FileNotFoundError:
        return None, False
    except OSError:
        return {}, False
    if stat.S_ISLNK(st_cp.st_mode):
        return None, False
    d, last_ts, lease = None, 0.0, float(default_lease)
    for wait in (0.02, 0.04, 0.06, 0):
        try:
            d = bake.read(path)
            last_ts = _iso_ts(d["heartbeat_utc"])
            lease = float(d["lease_sec"])
            break
        except FileNotFoundError:
            if not wait:
                return None, False
            time.sleep(wait)
        except OSError:
            if not wait:
                return {}, False
            time.sleep(wait)
        except (ValueError, KeyError, TypeError):
            if not wait:
                if _any_fresh_hb(dirs, jid, default_lease, now):
                    return {}, False
                try:
                    st = _io_retry(os.lstat, path, retry_not_found=True)
                except FileNotFoundError:
                    return None, False
                except OSError:
                    return {}, False
                if stat.S_ISLNK(st.st_mode):
                    return {}, False
                return {}, st.st_mtime + default_lease < now
            time.sleep(wait)
    nonce = d.get("nonce")
    if last_ts + lease < now and isinstance(nonce, str) and re.fullmatch(r"[0-9a-f]{1,64}", nonce):
        hb = dirs["active"] / f"{jid}.hb.{nonce}.json"
        if hb.is_symlink():
            return d, False
        for wait in (0.02, 0.04, 0.06, 0):
            try:
                hdoc = bake.read(hb)
                if isinstance(hdoc, dict) and hdoc.get("worker_id") == d.get("worker_id") and hdoc.get("nonce") == nonce:
                    last_ts = max(last_ts, _iso_ts(hdoc["heartbeat_utc"]))
                break
            except FileNotFoundError:
                if not wait:
                    try:
                        st = _io_retry(os.lstat, hb, retry_not_found=True)
                    except FileNotFoundError:
                        break
                    except OSError:
                        return d, False
                    if stat.S_ISLNK(st.st_mode) or st.st_mtime + lease >= now:
                        return d, False
                    break
                time.sleep(wait)
            except OSError:
                if not wait:
                    return d, False
                time.sleep(wait)
            except (ValueError, KeyError, TypeError):
                if not wait:
                    try:
                        st = _io_retry(os.lstat, hb, retry_not_found=True)
                    except FileNotFoundError:
                        break
                    except OSError:
                        return d, False
                    if stat.S_ISLNK(st.st_mode) or st.st_mtime + lease >= now:
                        return d, False
                    break
                time.sleep(wait)
    return d, last_ts + lease < now


def _mk_claim(job_id, worker_id, gpu, lease_sec, pin, spec, prev=None, now_ts=None):
    nonce, now = secrets.token_hex(12), utc_now(now_ts)
    extra = {"taken_over_from": prev.get("worker_id", "?")} if isinstance(prev, dict) else {}
    return dict(
        job_id=job_id, worker_id=worker_id, nonce=nonce, pin=pin,
        attempt_dir=f"{job_id}.attempt-{nonce[:8]}.tmp", claimed_utc=now,
        heartbeat_utc=now, lease_sec=int(lease_sec), gpu=gpu, spec=spec, **extra,
    )


class _LockLease:
    """Handle yielded by _job_lock; truthy when held, with assert_valid() to recheck TTL and owner."""
    def __init__(self, lock_path, worker_id, nonce, ttl, acquired_wall, acquired_mono, held):
        self.lock_path = lock_path
        self.worker_id = worker_id
        self.nonce = nonce
        self.ttl = ttl
        self.acquired_wall = acquired_wall
        self.acquired_mono = acquired_mono
        self.held = held

    def __bool__(self):
        return self.held

    def is_expired(self):
        return (
            not self.held
            or time.time() >= self.acquired_wall + self.ttl
            or time.monotonic() >= self.acquired_mono + self.ttl
        )

    def assert_valid(self):
        if self.is_expired():
            raise _LeaseLost(f"takeover lock expired for {self.lock_path.name}")
        try:
            if self.lock_path.is_symlink():
                raise _LeaseLost(f"symlink takeover lock {self.lock_path.name}")
            cur = _io_retry(bake.read, self.lock_path, retry_not_found=True)
        except FileNotFoundError as exc:
            raise _LeaseLost(f"takeover lock lost for {self.lock_path.name}") from exc
        except ValueError as exc:
            raise _LeaseLost(f"corrupt takeover lock {self.lock_path.name}") from exc
        if self.is_expired() or not (
            isinstance(cur, dict) and cur.get("worker_id") == self.worker_id and cur.get("nonce") == self.nonce
        ):
            raise _LeaseLost(f"takeover lock moved for {self.lock_path.name}")


@contextlib.contextmanager
def _job_lock(dirs, jid, worker_id, lease_sec, wait_sec=0.3):
    lock = _io_retry(bake.safe_file, dirs["active"], f"{jid}.takeover.lock", retry_not_found=True)
    lock_nonce = secrets.token_hex(12)
    lock_ttl = min(float(lease_sec), 300.0)
    held, end = False, time.monotonic() + wait_sec
    acquired_wall, acquired_mono = 0.0, 0.0
    while True:
        with contextlib.suppress(OSError):
            now_wall = time.time()
            payload = dict(worker_id=worker_id, nonce=lock_nonce, created_utc=utc_now(now_wall))
            if (held := create_exclusive_json(lock, payload)):
                acquired_wall, acquired_mono = now_wall, time.monotonic()
                break
            lock_ts = None
            with contextlib.suppress(OSError, ValueError, KeyError, TypeError):
                ldoc = bake.read(lock)
                if isinstance(ldoc, dict) and isinstance(ldoc.get("created_utc"), str):
                    lock_ts = _iso_ts(ldoc["created_utc"])
            if lock_ts is None:
                lock_ts = lock.stat().st_mtime
            if lock_ts + lock_ttl < time.time():
                lock.unlink(missing_ok=True)
        if time.monotonic() >= end:
            break
        time.sleep(0.03)
    lease = _LockLease(lock, worker_id, lock_nonce, lock_ttl, acquired_wall, acquired_mono, held)
    try:
        yield lease
    finally:
        if held:
            for wait in (0.02, 0.04, 0.06, 0):
                if lease.is_expired():
                    break
                try:
                    cur = bake.read(lock)
                    if not (isinstance(cur, dict) and cur.get("worker_id") == worker_id and cur.get("nonce") == lock_nonce):
                        break
                    if lease.is_expired():
                        break
                    lock.unlink(missing_ok=True)
                    break
                except FileNotFoundError:
                    break
                except OSError:
                    if not wait:
                        break
                    time.sleep(wait)
                except ValueError:
                    break


def _list_dir_retry(folder, fail_closed=False):
    """List directory entries with retry; when fail_closed=True, raise OSError on uncertain/ENOENT listings."""
    try:
        return sorted(_io_retry(os.listdir, folder, retry_not_found=True))
    except FileNotFoundError as exc:
        if fail_closed:
            raise OSError(f"Uncertain directory listing for {folder}: {exc}") from exc
        return []
    except OSError:
        if fail_closed:
            raise
        return []


def _lstat_retry(path, fail_closed=False):
    """Run os.lstat with retry; when fail_closed=True, wrap ENOENT as OSError."""
    try:
        return _io_retry(os.lstat, path, retry_not_found=True)
    except FileNotFoundError as exc:
        if fail_closed:
            raise OSError(f"Uncertain stat for {path}: {exc}") from exc
        return None
    except OSError:
        if fail_closed:
            raise
        return None


def _job_bakes(bakes_root, jid, exclude=None, fail_closed=False):
    try:
        entries = sorted(_io_retry(os.listdir, bakes_root, retry_not_found=True))
    except FileNotFoundError as exc:
        if fail_closed:
            parent_entries = _list_dir_retry(bakes_root.parent, fail_closed=True)
            if bakes_root.name in parent_entries:
                raise OSError(f"Uncertain bakes root {bakes_root}: {exc}") from exc
        return []
    except OSError:
        if fail_closed:
            raise
        return []
    prefix = f"{jid}.attempt-"
    names = ([jid] if jid in entries else []) + [n for n in entries if n.startswith(prefix) and n.endswith(".tmp")]
    out = []
    for name in names:
        cand = bakes_root / name
        if cand == exclude:
            continue
        st = _lstat_retry(cand, fail_closed=fail_closed)
        if st is not None and not stat.S_ISLNK(st.st_mode) and stat.S_ISDIR(st.st_mode):
            out.append(cand)
    return out


def _read_marker_retry(marker, fail_closed=False, fail_on_decode=False, fail_on_empty=False):
    """Read a JSON marker, retrying transient Drive I/O and empty/truncated decode blips."""
    for wait in (0.02, 0.04, 0.06, 0):
        try:
            return bake.read(marker)
        except Exception as exc:
            is_io = _is_io_error(exc, include_not_found=True)
            is_dec = isinstance(exc, (json.JSONDecodeError, ValueError))
            if wait and (is_io or is_dec):
                time.sleep(wait)
                continue
            is_empty = _is_empty_decode(exc) or (
                isinstance(exc, ValueError) and not isinstance(exc, (json.JSONDecodeError, UnicodeDecodeError))
            )
            if (
                _is_io_error(exc, include_not_found=fail_closed)
                or (fail_on_decode and is_dec)
                or (fail_on_empty and is_empty)
            ):
                raise OSError(f"Uncertain marker {marker}: {exc}") from exc
            return None


def _checkpoint_read_probe(ship_dir, doc):
    """Distinguish transient empty/I/O reads ('uncertain') from confirmed missing/0-byte ('missing') or readable ('all_nonempty')."""
    if doc is None:
        try:
            doc = _read_marker_retry(ship_dir / ".done.json", fail_closed=True, fail_on_empty=True)
        except OSError:
            return "uncertain"
    if not isinstance(doc, dict) or not isinstance(doc.get("sha256"), dict):
        return "missing"
    try:
        entries = set(_list_dir_retry(ship_dir, fail_closed=True))
    except OSError:
        return "uncertain"
    for fname, expected_sha in doc["sha256"].items():
        if expected_sha == _EMPTY_SHA256:
            continue
        if fname not in entries:
            return "missing"
        fpath = ship_dir / fname
        try:
            st = _io_retry(os.lstat, fpath, retry_not_found=True)
        except FileNotFoundError:
            return "missing"
        except OSError:
            return "uncertain"
        if st.st_size <= 0:
            return "missing"
        try:
            with fpath.open("rb") as fh:
                chunk = fh.read(1)
            if not chunk or bake.digest(fpath) == _EMPTY_SHA256:
                return "uncertain"
            if fname.endswith((".txt", ".json")) and not fpath.read_text(encoding="utf-8", errors="replace"):
                return "uncertain"
        except OSError:
            return "uncertain"
    return "all_nonempty"


def _check_ship(
    src, name, code, tab_pin, fail_closed=False, fail_on_decode=False,
    fail_on_empty=False, fail_on_stat_miss=None, skip_exists=False, doc=None,
):
    """Verify a single ship folder via bake.checkpoint() without reading voidsworn_inputs."""
    if fail_on_stat_miss is None:
        fail_on_stat_miss = fail_closed
    st = _lstat_retry(src, fail_closed=fail_closed)
    if st is None or stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        return None
    if not fail_closed and not skip_exists and not (src / name / ".done.json").exists():
        return None
    try:
        return _verify_retry(bake.checkpoint, src, name, code, tab_pin, retry_all_errors=True)
    except Exception as exc:
        if (
            _is_io_error(exc, include_not_found=fail_closed)
            or (fail_on_stat_miss and _is_missing_stat_error(exc, src / name, doc))
            or (fail_on_decode and isinstance(exc, json.JSONDecodeError))
            or (fail_on_empty and _is_empty_decode(exc))
        ):
            raise OSError(f"Uncertain checkpoint for {name}: {exc}") from exc
        if fail_on_empty:
            probe = _checkpoint_read_probe(src / name, doc)
            if probe == "uncertain":
                raise OSError(f"Uncertain checkpoint read for {name}: {exc}") from exc
            if probe == "all_nonempty":
                try:
                    return bake.checkpoint(src, name, code, tab_pin)
                except Exception as exc2:
                    if (
                        _is_io_error(exc2, include_not_found=fail_closed)
                        or (fail_on_stat_miss and _is_missing_stat_error(exc2, src / name, doc))
                        or (fail_on_decode and isinstance(exc2, json.JSONDecodeError))
                        or _is_empty_decode(exc2)
                    ):
                        raise OSError(f"Uncertain checkpoint for {name}: {exc2}") from exc2
        return None


def _read_manifest_strict(folder, fail_closed=False, fail_on_empty=False):
    """Read run_manifest.json, retrying transient Drive errors and failing closed when requested."""
    mp = folder / "run_manifest.json"
    if mp.is_symlink():
        if fail_closed:
            raise OSError(f"Symlink manifest {mp}")
        return None
    if fail_on_empty:
        mst = _lstat_retry(mp, fail_closed=fail_closed)
        if mst is None or stat.S_ISLNK(mst.st_mode) or not stat.S_ISREG(mst.st_mode):
            return None
        fail_on_empty = mst.st_size > 0
    doc = _read_marker_retry(mp, fail_closed=fail_closed, fail_on_empty=fail_on_empty)
    return doc if isinstance(doc, dict) else None


def _collect_verified(srcs, spec, targets, tab_pin, trusted_src=None, fail_closed=False):
    """Collect checkpoint-verified ships only from sources with a readable manifest matching pin, purpose, and bake_res."""
    found, manifest = {}, None
    for src in srcs:
        st = _lstat_retry(src, fail_closed=fail_closed)
        if st is None or stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
            continue
        src_entries = _list_dir_retry(src, fail_closed=fail_closed)
        if "run_manifest.json" in src_entries:
            src_doc = _read_manifest_strict(src, fail_closed=fail_closed, fail_on_empty=fail_closed)
        else:
            src_doc = None
        if src_doc is None:
            if src != trusted_src:
                continue
        else:
            if src_doc.get("git_sha") != tab_pin or src_doc.get("purpose", "review") != spec["purpose"]:
                continue
            if src_doc.get("bake_res_override") != spec["bake_res"]:
                continue
            if manifest is None and src_doc.get("targets") == targets:
                manifest = src_doc
        for name, code in targets.items():
            if name in found or name not in src_entries:
                continue
            ship_dir = src / name
            sst = _lstat_retry(ship_dir, fail_closed=fail_closed)
            if sst is None or stat.S_ISLNK(sst.st_mode) or not stat.S_ISDIR(sst.st_mode):
                continue
            ship_entries = _list_dir_retry(ship_dir, fail_closed=fail_closed)
            if ".done.json" not in ship_entries:
                continue
            marker = ship_dir / ".done.json"
            mst = _lstat_retry(marker, fail_closed=fail_closed)
            if mst is None or stat.S_ISLNK(mst.st_mode) or not stat.S_ISREG(mst.st_mode):
                continue
            empty_uncertain = fail_closed and mst.st_size > 0
            doc = None
            if fail_closed:
                doc = _read_marker_retry(
                    marker, fail_closed=True,
                    fail_on_decode=(src == trusted_src),
                    fail_on_empty=empty_uncertain,
                )
                if not isinstance(doc, dict) or doc.get("git_sha") != tab_pin:
                    continue
            if (rec := _check_ship(
                src, name, code, tab_pin,
                fail_closed=fail_closed,
                fail_on_decode=(fail_closed and src == trusted_src),
                fail_on_empty=empty_uncertain,
                fail_on_stat_miss=fail_closed,
                skip_exists=True,
                doc=doc,
            )) is not None:
                found[name] = (src, rec)
    return found, manifest


def _folder_verified_ships(
    folder, tab_pin, skip_names=(), only_names=None, fail_closed=False, fail_on_decode=False, fail_on_empty=False,
):
    """Return sorted (name, code) pairs for checkpoint-verified ships at tab_pin inside folder."""
    st = _lstat_retry(folder, fail_closed=fail_closed)
    if st is None or stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        return []
    verified = []
    for name in _list_dir_retry(folder, fail_closed=fail_closed):
        if name in skip_names or name == "run_manifest.json" or name.endswith(".tmp"):
            continue
        if only_names is not None and name not in only_names:
            continue
        ship_dir = folder / name
        sst = _lstat_retry(ship_dir, fail_closed=fail_closed)
        if sst is None or stat.S_ISLNK(sst.st_mode) or not stat.S_ISDIR(sst.st_mode):
            continue
        ship_entries = _list_dir_retry(ship_dir, fail_closed=fail_closed)
        if ".done.json" not in ship_entries:
            continue
        marker = ship_dir / ".done.json"
        mst = _lstat_retry(marker, fail_closed=fail_closed)
        if mst is None or stat.S_ISLNK(mst.st_mode) or not stat.S_ISREG(mst.st_mode):
            continue
        empty_uncertain = fail_on_empty and mst.st_size > 0
        doc = _read_marker_retry(
            marker, fail_closed=fail_closed, fail_on_decode=fail_on_decode, fail_on_empty=empty_uncertain,
        )
        if not isinstance(doc, dict) or doc.get("git_sha") != tab_pin:
            continue
        code = doc.get("code")
        if (
            isinstance(code, str)
            and code
            and _check_ship(
                folder, name, code, tab_pin,
                fail_closed=fail_closed, fail_on_decode=fail_on_decode,
                fail_on_empty=empty_uncertain, skip_exists=True, doc=doc,
            ) is not None
        ):
            verified.append((name, code))
    return verified


def _saved_run_conflict(bakes_root, jid, spec, targets, tab_pin, exclude=None):
    """Return a skip reason if saved bakes at tab_pin would be overwritten by a narrower, mismatched, or unmanifested run."""
    extras = set()
    mismatch = None
    unmanifested = False
    target_set = set(targets)
    for folder in _job_bakes(bakes_root, jid, exclude=exclude, fail_closed=True):
        extra_ships = _folder_verified_ships(
            folder, tab_pin, skip_names=target_set, fail_closed=True, fail_on_empty=True
        )
        in_target_ships = _folder_verified_ships(
            folder, tab_pin, only_names=target_set, fail_closed=True, fail_on_empty=True
        )
        saved_ships = extra_ships + in_target_ships
        if not saved_ships:
            continue
        for name, _ in extra_ships:
            extras.add(name)
        doc = _read_manifest_strict(folder, fail_closed=False, fail_on_empty=True)
        if doc is None:
            unmanifested = True
        elif doc.get("git_sha") == tab_pin:
            saved_pur = doc.get("purpose", "review")
            saved_res = doc.get("bake_res_override")
            if saved_pur != spec["purpose"] or saved_res != spec["bake_res"]:
                mismatch = f"purpose={saved_pur} bake_res={saved_res}"
        else:
            unmanifested = True
    if extras:
        return f"saved folder already has verified ship(s) not in this selection: {', '.join(sorted(extras))} (use a new job_id or include all ships)"
    if mismatch:
        return f"saved folder already has verified ship(s) for {mismatch} (use a new job_id)"
    if unmanifested:
        return f"saved folder has verified ship(s) at {tab_pin} with missing or unreadable run_manifest.json (use a new job_id)"
    return None


def _copy_ship_dir(sd, target_dir):
    """Copy a single verified ship folder without wrapping OSErrors into shutil.Error."""
    bake.require(not sd.is_symlink(), f"Link in {sd}")
    if not sd.is_dir():
        raise FileNotFoundError(sd)
    sd_root = sd.resolve()
    entries = sorted(sd.rglob("*"))
    bake.require(all(not p.is_symlink() and p.resolve().is_relative_to(sd_root) for p in entries), f"Link in {sd}")
    target_dir.mkdir(parents=True, exist_ok=True)
    for src_path in entries:
        if src_path.name.endswith(".tmp"):
            continue
        dst_path = target_dir / src_path.relative_to(sd)
        if src_path.is_dir():
            dst_path.mkdir(parents=True, exist_ok=True)
        else:
            dst_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src_path, dst_path)


def _source_definitely_vanished(src, name):
    """Return True only when a temporary attempt source is definitively absent from parent listings."""
    if not src.name.endswith(".tmp"):
        return False
    try:
        parent_entries = _list_dir_retry(src.parent, fail_closed=True)
        if src.name not in parent_entries:
            return True
        src_entries = _list_dir_retry(src, fail_closed=True)
        return name not in src_entries
    except OSError:
        return False


def _stage_verified(found, manifest, dst, spec, targets, tab_pin, inp, allow_vanished=False):
    """Write matching run_manifest.json first, then copy checkpoint-verified ships safely into dst."""
    if not found:
        return []
    done, pins, blocked = {}, {}, {}
    old_pins = manifest.get("inputs", {}) if isinstance(manifest, dict) and isinstance(manifest.get("inputs"), dict) else {}
    old_blk = manifest.get("blocked", {}) if isinstance(manifest, dict) and isinstance(manifest.get("blocked"), dict) else {}
    _io_retry(dst.mkdir, parents=True, exist_ok=True)
    # Persist matching pin, purpose, and bake_res BEFORE copying any ship receipts so cut-off resumes never stall.
    init_pins = {n: rec["inputs"] for n, (_, rec) in found.items()}
    init_blk = {}
    for name in targets:
        if name in init_pins:
            continue
        if isinstance(old_pins.get(name), dict) and old_pins[name]:
            init_pins[name] = old_pins[name]
        elif name in old_blk:
            init_blk[name] = old_blk[name]
        else:
            init_blk[name] = "unfinished"
    _io_retry(bake.write_run, dst, tab_pin, targets, {}, init_pins, init_blk, spec["bake_res"], spec["purpose"], retry_not_found=True)
    for name, (src, rec) in found.items():
        sd = _io_retry(bake.safe_file, src, name, retry_not_found=True)
        target_dir = _io_retry(bake.safe_file, dst, name, retry_not_found=True)
        try:
            _io_retry(_copy_ship_dir, sd, target_dir, retry_not_found=True)
        except (FileNotFoundError, shutil.Error) as exc:
            if target_dir.exists() and not target_dir.is_symlink():
                shutil.rmtree(target_dir, ignore_errors=True)
            if not allow_vanished or not _source_definitely_vanished(src, name):
                raise OSError(f"Uncertain seed copy for {name}: {exc}") from exc
            print(f"WARN seed {name}: source vanished during copy ({exc}), will rebake", flush=True)
            continue
        try:
            _verify_retry(bake.checkpoint, dst, name, targets[name], tab_pin, retry_all_errors=True)
        except (FileNotFoundError, ValueError) as exc:
            if target_dir.exists() and not target_dir.is_symlink():
                shutil.rmtree(target_dir, ignore_errors=True)
            if not allow_vanished or not _source_definitely_vanished(src, name):
                raise OSError(f"Uncertain staged checkpoint for {name}: {exc}") from exc
            print(f"WARN seed {name}: source disappeared mid-copy ({exc}), will rebake", flush=True)
            continue
        done[name] = rec
        pins[name] = rec["inputs"]
    if not done and allow_vanished:
        return []
    for name in targets:
        if name in done:
            continue
        if isinstance(old_pins.get(name), dict) and old_pins[name]:
            pins[name] = old_pins[name]
        elif name in old_blk:
            blocked[name] = old_blk[name]
        elif inp is not None:
            try:
                pins[name] = _io_retry(bake.fingerprint, name, inp, retry_not_found=True)[1]
            except Exception as exc:
                if _is_io_error(exc):
                    raise
                blocked[name] = str(exc)
        else:
            blocked[name] = "unfinished"
    _io_retry(bake.write_run, dst, tab_pin, targets, done, pins, blocked, spec["bake_res"], spec["purpose"], retry_not_found=True)
    return sorted(done)


def _seed_attempt(bakes_root, jid, attempt_dir, spec, targets, tab_pin, inp):
    srcs = _job_bakes(bakes_root, jid, exclude=attempt_dir, fail_closed=True)
    found, manifest = _collect_verified(srcs, spec, targets, tab_pin, fail_closed=True)
    if found:
        seeded = _stage_verified(found, manifest, attempt_dir, spec, targets, tab_pin, inp, allow_vanished=True)
        if seeded:
            return set(seeded)
    if inp is None:
        return set()
    pins = {}
    for name in targets:
        try:
            pins[name] = _io_retry(bake.fingerprint, name, inp, retry_not_found=True)[1]
        except Exception as exc:
            if _is_io_error(exc):
                raise
            return set()
    _io_retry(attempt_dir.mkdir, parents=True, exist_ok=True)
    _io_retry(bake.write_run, attempt_dir, tab_pin, targets, {}, pins, {}, spec["bake_res"], spec["purpose"], retry_not_found=True)
    return set()


def _publish_safe(stage, dst, check_owned=None):
    tried = [False]

    def pub():
        prev = stage.with_suffix(".previous.tmp")
        if tried[0] and not stage.exists() and dst.exists():
            return
        if dst.exists() and prev.exists() and not prev.is_symlink():
            shutil.rmtree(prev, ignore_errors=True)
        tried[0] = True
        bake.publish(stage, dst)

    try:
        _io_retry(pub, retry_not_found=True, before_attempt=check_owned)
    except FileNotFoundError as exc:
        raise OSError(f"Publish stage unavailable for {dst}: {exc}") from exc


def _live_attempt_name(active_dir, jid):
    """Return active claim's attempt_dir name if a claim exists, '*' if uncertain, or None if absent."""
    if active_dir is None:
        return None
    cp = active_dir / f"{jid}.claim.json"
    try:
        st = _io_retry(os.lstat, cp, retry_not_found=True)
    except FileNotFoundError:
        return None
    except OSError:
        return "*"
    if stat.S_ISLNK(st.st_mode):
        return "*"
    try:
        doc = _io_retry(bake.read, cp, retry_not_found=True)
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        return "*"
    if isinstance(doc, dict) and isinstance(doc.get("attempt_dir"), str) and doc["attempt_dir"]:
        return doc["attempt_dir"]
    return "*"


def _folder_has_unsaved_marker(folder, already_saved):
    """Return True if folder has any ship subdir outside already_saved containing a .done.json marker."""
    st = _lstat_retry(folder, fail_closed=True)
    if st is None or stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        return False
    for name in _list_dir_retry(folder, fail_closed=True):
        if name in already_saved or name == "run_manifest.json" or name.endswith(".tmp"):
            continue
        ship_dir = folder / name
        sst = _lstat_retry(ship_dir, fail_closed=True)
        if sst is None or stat.S_ISLNK(sst.st_mode) or not stat.S_ISDIR(sst.st_mode):
            continue
        if ".done.json" in _list_dir_retry(ship_dir, fail_closed=True):
            return True
    return False


def _safe_cleanup_attempts(bakes_root, jid, out_dir, targets, tab_pin, active_dir=None, check_can_clean=None):
    """Delete <jid>.*.tmp only once every ship with a .done.json marker inside it has a verified copy in out_dir."""
    prefix = f"{jid}."
    bakes_entries = _list_dir_retry(bakes_root, fail_closed=False)
    for name in bakes_entries:
        if not (name.startswith(prefix) and name.endswith(".tmp")):
            continue
        if check_can_clean is not None and not check_can_clean():
            return
        live_attempt = _live_attempt_name(active_dir, jid)
        if live_attempt == "*":
            return
        if live_attempt == name:
            continue
        folder = bakes_root / name
        st = _lstat_retry(folder, fail_closed=False)
        if st is None or stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
            continue
        can_delete = True
        try:
            already_saved = set()
            if targets is not None and out_dir.name in bakes_entries:
                out_entries = _list_dir_retry(out_dir, fail_closed=True)
                for ship_name, code in targets.items():
                    if ship_name not in out_entries:
                        continue
                    sd = out_dir / ship_name
                    sst = _lstat_retry(sd, fail_closed=True)
                    if sst is None or stat.S_ISLNK(sst.st_mode) or not stat.S_ISDIR(sst.st_mode):
                        continue
                    if ".done.json" not in _list_dir_retry(sd, fail_closed=True):
                        continue
                    if _check_ship(
                        out_dir, ship_name, code, tab_pin,
                        fail_closed=True, fail_on_decode=True, skip_exists=True,
                    ) is not None:
                        already_saved.add(ship_name)
            if _folder_has_unsaved_marker(folder, already_saved):
                can_delete = False
        except OSError:
            can_delete = False
        if can_delete:
            if check_can_clean is not None and not check_can_clean():
                return
            if _live_attempt_name(active_dir, jid) in ("*", name):
                continue
            shutil.rmtree(folder, ignore_errors=True)


def _inspect(dirs, bakes_root, jid, lease_sec, pin, rem):
    pend = _io_retry(bake.safe_file, dirs["pending"], f"{jid}.json")
    cp = _io_retry(bake.safe_file, dirs["active"], f"{jid}.claim.json")
    old, stale = _read_claim(dirs, jid, cp, lease_sec, time.time())
    if old is not None and not stale:
        return "active", old.get("worker_id", "unknown"), None, None, None, pend, cp
    try:
        raw = _verify_retry(bake.read, pend, retry_decode=True)
    except FileNotFoundError:
        if old is None:
            return "gone", None, None, None, None, pend, cp
        raw = old.get("spec") if isinstance(old, dict) else None
    except json.JSONDecodeError as exc:
        if _is_empty_decode(exc):
            raise OSError(f"Uncertain empty pending spec {pend}: {exc}") from exc
        raw = None
    except ValueError:
        raw = None
    try:
        spec = _parse_spec_fields(raw, expected_id=jid)
    except BAD_DATA:
        return "invalid", old, raw, None, None, pend, cp
    if spec["pin"]:
        pins = {spec["pin"]}
    else:
        pins = {p for p in (old.get("pin") if isinstance(old, dict) else "",) if isinstance(p, str) and PIN_RE.fullmatch(p)}
        for b in _job_bakes(bakes_root, jid, fail_closed=True):
            b_entries = _list_dir_retry(b, fail_closed=True)
            cand_files = [b / "run_manifest.json"] if "run_manifest.json" in b_entries else []
            for sub in b_entries:
                if sub == "run_manifest.json" or sub.endswith(".tmp"):
                    continue
                sub_dir = b / sub
                sst = _lstat_retry(sub_dir, fail_closed=True)
                if sst is None or stat.S_ISLNK(sst.st_mode) or not stat.S_ISDIR(sst.st_mode):
                    continue
                if ".done.json" in _list_dir_retry(sub_dir, fail_closed=True):
                    cand_files.append(sub_dir / ".done.json")
            for p in cand_files:
                pst = _lstat_retry(p, fail_closed=True)
                if pst is None or stat.S_ISLNK(pst.st_mode) or not stat.S_ISREG(pst.st_mode):
                    continue
                doc = _read_marker_retry(
                    p, fail_closed=True,
                    fail_on_decode=(p.name == "run_manifest.json"),
                    fail_on_empty=(pst.st_size > 0),
                )
                if not isinstance(doc, dict):
                    continue
                if p.name == "run_manifest.json" and not doc.get("completed"):
                    continue
                if PIN_RE.fullmatch(sha := str(doc.get("git_sha", ""))):
                    pins.add(sha)
    if pins and pins != {pin}:
        return "skip", f"pinned to {sorted(pins)[0]} (set PIN={sorted(pins)[0]} in cell 3)", None, None, {}, pend, cp
    try:
        targets = bake.select(spec["faction"], spec["ships"])
    except BAD_DATA:
        return "invalid", old, raw, None, None, pend, cp
    if (conflict := _saved_run_conflict(bakes_root, jid, spec, targets, pin)):
        return "skip", conflict, None, None, targets, pend, cp
    if len(targets) > rem:
        return "skip", f"needs {len(targets)} ship(s) (budget {rem})", None, None, targets, pend, cp
    return "ready", old, raw, spec, targets, pend, cp


def claim_next(drive_root, worker_id, pin, gpu="unknown", lease_sec=5400, settle_sec=0.0,
               tab_index=1, tab_count=1, remaining_ships=5, skipped=None, lease_clock=None):
    dirs, bakes_root = queue_dirs(drive_root), Path(drive_root) / BAKES_DIR
    bake.require(1 <= tab_index <= tab_count and not bakes_root.is_symlink(), f"Invalid tab shard {tab_index}/{tab_count}")
    for jid in _io_retry(_candidates, dirs, tab_index, tab_count, retry_not_found=True):
        if skipped and jid in skipped:
            continue
        claim_wall, claim_mono = 0.0, 0.0
        with _job_lock(dirs, jid, worker_id, lease_sec) as held:
            if not held:
                continue
            try:
                if _is_terminal(dirs, jid):
                    continue
                kind, cur, raw, spec, targets, pend, cp = _inspect(dirs, bakes_root, jid, lease_sec, pin, remaining_ships)
                if kind in ("ready", "invalid"):
                    claim_wall, claim_mono = time.time(), time.monotonic()
                    claim = _mk_claim(jid, worker_id, gpu, lease_sec, pin, raw, cur, now_ts=claim_wall)
                    if cur is not None:
                        old_wid = cur.get("worker_id") if isinstance(cur, dict) else None
                        old_nonce = cur.get("nonce") if isinstance(cur, dict) else None

                        def check_takeover():
                            held.assert_valid()
                            if _is_terminal(dirs, jid):
                                raise _LeaseLost(f"terminal receipt appeared for {jid}")
                            cur_now, stale_now = _read_claim(dirs, jid, cp, lease_sec, time.time())
                            if cur_now is None or not stale_now:
                                raise _LeaseLost(f"claim no longer stale for {jid}")
                            if isinstance(cur_now, dict) and (
                                cur_now.get("worker_id") != old_wid or cur_now.get("nonce") != old_nonce
                            ):
                                raise _LeaseLost(f"claim changed owner during takeover of {jid}")
                            held.assert_valid()

                        try:
                            replace_json(cp, claim, retry_not_found=True, before_attempt=check_takeover)
                        except _LeaseLost:
                            if claim_state(dirs, jid, cp, worker_id, claim["nonce"], 2) != "owned":
                                raise
                        if isinstance(old_nonce, str) and re.fullmatch(r"[0-9a-f]{1,64}", old_nonce):
                            if claim_state(dirs, jid, cp, worker_id, claim["nonce"], 2) == "owned":
                                _unlink_safe(dirs["active"] / f"{jid}.hb.{old_nonce}.json")
                    else:
                        def check_create():
                            held.assert_valid()
                            if _is_terminal(dirs, jid):
                                raise _LeaseLost(f"terminal receipt appeared for {jid}")

                        if not (pend.exists() and _io_retry(
                                create_exclusive_json, cp, claim, retry_not_found=True, before_attempt=check_create)):
                            continue
            except _LeaseLost as exc:
                msg = f"claim expired before launch ({exc})"
                print(f"SKIP {jid}: {msg}", flush=True)
                if skipped is not None:
                    skipped[jid] = msg
                continue
            except Exception as exc:
                if not _is_io_error(exc, include_not_found=True):
                    raise
                kind, cur = "skip", f"transient I/O error: {exc}"
            if kind == "skip":
                print(f"SKIP {jid}: {cur}", flush=True)
                if skipped is not None:
                    skipped[jid] = cur
            if kind not in ("ready", "invalid"):
                continue
        if settle_sec > 0:
            time.sleep(settle_sec)
        if _lease_expired([claim_wall, claim_mono], float(lease_sec)):
            msg = f"lease expired before launch for {jid}"
            print(f"SKIP {jid}: {msg}", flush=True)
            if skipped is not None:
                skipped[jid] = msg
            continue
        if claim_state(dirs, jid, cp, worker_id, claim["nonce"], 4) == "owned" and (cur is not None or pend.exists()):
            if _lease_expired([claim_wall, claim_mono], float(lease_sec)):
                msg = f"lease expired before launch for {jid}"
                print(f"SKIP {jid}: {msg}", flush=True)
                if skipped is not None:
                    skipped[jid] = msg
                continue
            if lease_clock is not None:
                lease_clock[:] = [claim_wall, claim_mono]
            return jid, claim, spec, targets
    return None


def _runner_cmd(out_dir, spec, pin, inputs):
    cmd = bake.python(bake.__file__, "--pin", pin, "--out-dir", out_dir, "--inputs", inputs,
                      "--faction", spec["faction"], "--purpose", spec["purpose"])
    if spec.get("strict"):
        cmd.append("--strict")
    if spec.get("ships"):
        cmd += ["--ships", spec["ships"]]
    if spec.get("bake_res") is not None:
        cmd += ["--bake-res", str(spec["bake_res"])]
    return cmd


def _stop_proc(proc):
    with contextlib.suppress(OSError):
        if proc.poll() is None and hasattr(os, "killpg"):
            os.killpg(proc.pid, signal.SIGTERM)
        elif proc.poll() is None:
            proc.terminate()


def _run_child(cmd, lost_evt, proc_box):
    out = []
    with Popen(list(map(str, cmd)), stdout=PIPE, stderr=STDOUT, text=True,
               errors="replace", start_new_session=os.name == "posix") as proc:
        proc_box.append(proc)
        if lost_evt.is_set():
            _stop_proc(proc)
        for line in proc.stdout:
            out.append(line)
            print(line, end="", flush=True)
    if not lost_evt.is_set() and proc.returncode != 0:
        tail = "".join(out)[-4000:]
        msg = f"colab_bake_runner exited {proc.returncode}\n{tail}"
        if _SUBPROC_IO_RE.search(tail):
            raise OSError(msg)
        raise ValueError(msg)
    return "".join(out)


def _lease_expired(last_beat, lease_sec):
    return time.time() >= last_beat[0] + lease_sec or time.monotonic() >= last_beat[1] + lease_sec


def _assert_owned(dirs, jid, cp, worker_id, nonce, last_beat, lease_sec, lost_evt, retries=4):
    """Verify the current worker still holds an unexpired lease and active claim ownership."""
    if lost_evt.is_set() or _lease_expired(last_beat, float(lease_sec)):
        lost_evt.set()
        raise _LeaseLost(f"lease expired for {jid}")
    st = claim_state(dirs, jid, cp, worker_id, nonce, retries)
    if st == "lost" or lost_evt.is_set() or _lease_expired(last_beat, float(lease_sec)):
        lost_evt.set()
        raise _LeaseLost(f"lease lost for {jid}")
    if st != "owned":
        raise OSError(f"claim {st}")


def _unlink_claim_if_owned(dirs, jid, cp, worker_id, nonce, last_beat, lease_sec, allow_terminal=False):
    """Unlink cp only while unexpired and cp still names our exact (worker_id, nonce) on every retry."""
    for wait in (0.02, 0.04, 0.06, 0):
        if _lease_expired(last_beat, float(lease_sec)):
            return False
        try:
            if cp.is_symlink():
                return False
            cur = bake.read(cp)
            if not (isinstance(cur, dict) and cur.get("worker_id") == worker_id and cur.get("nonce") == nonce):
                return False
            if not allow_terminal and _is_terminal(dirs, jid):
                return False
            if _lease_expired(last_beat, float(lease_sec)):
                return False
            cp.unlink(missing_ok=True)
            return True
        except FileNotFoundError:
            return False
        except OSError:
            if not wait:
                return False
            time.sleep(wait)
        except ValueError:
            return False
    return False


def _beat_once(dirs, jid, cp, hb_path, claim, lost_evt, proc_box, last_beat):
    """Write a per-owner heartbeat file only while this claim is unexpired and still owned."""
    wid, nonce, ls = claim["worker_id"], claim["nonce"], float(claim["lease_sec"])
    if _lease_expired(last_beat, ls):
        lost_evt.set()
        if proc_box:
            _stop_proc(proc_box[0])
        return False
    st = claim_state(dirs, jid, cp, wid, nonce)
    if st == "lost":
        lost_evt.set()
        if proc_box:
            _stop_proc(proc_box[0])
        return False
    if st == "unknown":
        print(f"HEARTBEAT WARN {jid}: keeping lease", flush=True)
        return True
    now_wall, now_mono = time.time(), time.monotonic()
    if now_wall >= last_beat[0] + ls or now_mono >= last_beat[1] + ls:
        lost_evt.set()
        if proc_box:
            _stop_proc(proc_box[0])
        return False

    def check_hb_live():
        if _lease_expired(last_beat, ls):
            raise _LeaseLost(f"lease expired for {jid}")
        if claim_state(dirs, jid, cp, wid, nonce) == "lost" or _lease_expired(last_beat, ls):
            raise _LeaseLost(f"lease lost for {jid}")

    try:
        replace_json(
            hb_path,
            dict(job_id=jid, worker_id=wid, nonce=nonce, heartbeat_utc=utc_now(now_wall)),
            before_attempt=check_hb_live,
        )
    except _LeaseLost:
        lost_evt.set()
        if proc_box:
            _stop_proc(proc_box[0])
        return False
    post_wall, post_mono = time.time(), time.monotonic()
    if (
        post_wall >= last_beat[0] + ls
        or post_mono >= last_beat[1] + ls
        or claim_state(dirs, jid, cp, wid, nonce) == "lost"
        or _lease_expired(last_beat, ls)
    ):
        lost_evt.set()
        if proc_box:
            _stop_proc(proc_box[0])
        return False
    last_beat[:] = [now_wall, now_mono]
    return True


def _beat(dirs, jid, cp, hb_path, claim, stop_evt, lost_evt, proc_box, last_beat):
    ls = float(claim["lease_sec"])
    while not stop_evt.wait(max(0.05, min(60.0, ls / 6.0))):
        try:
            if not _beat_once(dirs, jid, cp, hb_path, claim, lost_evt, proc_box, last_beat):
                return
        except OSError as exc:
            print(f"HEARTBEAT WARN {jid}: {exc}, keeping lease", flush=True)


def queue_status(drive_root):
    dirs, now = queue_dirs(drive_root), time.time()
    cl = [
        (j, exp)
        for j, cp in _safe_items(dirs["active"], ".claim.json")
        if not _is_terminal(dirs, j)
        for d, exp in [_read_claim(dirs, j, cp, 5400, now)]
        if d is not None
    ]
    st = {b: [j for j, _ in _safe_items(dirs[b]) if b != "pending" or not _is_terminal(dirs, j)] for b in ("pending", "done", "failed")}
    st.update(active=[j for j, _ in cl], stale=[j for j, e in cl if e])
    print(f"Queue: pending={len(st['pending'])} active={len(st['active'])} (stale={len(st['stale'])}) done={len(st['done'])} failed={len(st['failed'])}")
    return st


def _preserve_partial(attempt_dir, out_dir, bakes_root, jid, nonce, spec, targets, tab_pin, inp, check_owned=None):
    if spec is None or not targets:
        return []
    bakes_entries = _list_dir_retry(bakes_root, fail_closed=True)
    srcs = ([attempt_dir] if attempt_dir.name in bakes_entries else []) + _job_bakes(
        bakes_root, jid, exclude=attempt_dir, fail_closed=True
    )
    if not srcs:
        return []
    found, manifest = _collect_verified(srcs, spec, targets, tab_pin, trusted_src=attempt_dir, fail_closed=True)
    if not found:
        return []
    stage = _io_retry(bake.safe_file, bakes_root, f"{jid}.partial-{nonce[:8]}.tmp", retry_not_found=True)
    try:
        saved = _stage_verified(found, manifest, stage, spec, targets, tab_pin, inp)
        if saved:
            _publish_safe(stage, out_dir, check_owned=check_owned)
        return saved
    finally:
        if stage.exists() and not stage.is_symlink():
            shutil.rmtree(stage, ignore_errors=True)


def _snapshot_seeded(attempt_dir, seeded):
    """Snapshot each seeded ship's staged .done.json (digest, mtime_ns, ino) before runner launch."""
    snap = {}
    for name in seeded:
        marker = attempt_dir / name / ".done.json"
        try:
            st = _io_retry(os.lstat, marker, retry_not_found=True)
            raw = _io_retry(marker.read_bytes, retry_not_found=True)
            snap[name] = (hashlib.sha256(raw).hexdigest(), st.st_mtime_ns, st.st_ino)
        except OSError:
            snap[name] = None
    return snap


def _unchanged_seeded(attempt_dir, seeded_snap):
    """Return seeded ships whose staged .done.json is provably unchanged since before runner launch."""
    unchanged = set()
    for name, before in seeded_snap.items():
        if before is None:
            continue
        marker = attempt_dir / name / ".done.json"
        try:
            st = _io_retry(os.lstat, marker, retry_not_found=True)
            raw = _io_retry(marker.read_bytes, retry_not_found=True)
            if (hashlib.sha256(raw).hexdigest(), st.st_mtime_ns, st.st_ino) == before:
                unchanged.add(name)
        except OSError:
            continue
    return unchanged


def run_loop(drive_root, pin="", max_ships=5, lease_sec=5400, worker_id=None, gpu=None, settle_sec=None,
             runner_fn=None, inputs_dir=None, dry_run=False, tab_index=1, tab_count=1):
    drive_root, dirs = Path(drive_root), queue_dirs(drive_root)
    res = dict(done=[], failed=[], skipped={}, ships=0)
    bakes_root = drive_root / BAKES_DIR
    inputs = Path(inputs_dir or drive_root / INPUTS_DIR)
    head = bake.git("rev-parse", "HEAD").lower()
    tab_pin = (pin or head).lower()
    bake.require(PIN_RE.fullmatch(head) and tab_pin == head, f"Tab --pin {tab_pin} must match checkout HEAD {head}")
    bake.require(max_ships >= 1 and 1 <= tab_index <= tab_count and not bakes_root.is_symlink(), "Invalid options")
    if dry_run:
        queue_status(drive_root)
        for jid in _candidates(dirs, tab_index, tab_count):
            try:
                kind, info, _, _, targets, _, _ = _inspect(dirs, bakes_root, jid, lease_sec, tab_pin, max_ships)
            except Exception as exc:
                if not _is_io_error(exc, include_not_found=True):
                    raise
                kind, info, targets = "skip", f"transient I/O error: {exc}", {}
            print(f"PREVIEW {kind.upper()} {jid}: {f'{len(targets)} ship(s) {sorted(targets)}' if kind == 'ready' else info}")
        return res
    worker_id = worker_id or f"{socket.gethostname()}-{os.getpid()}-{secrets.token_hex(4)}"
    gpu = gpu or os.environ.get("COLAB_GPU") or "unknown"
    settle = (1.0 if sys.platform == "linux" and str(drive_root).startswith("/content/drive") else 0.0) if settle_sec is None else settle_sec
    _io_retry(bakes_root.mkdir, parents=True, exist_ok=True)
    while res["ships"] < max_ships:
        lease_clock = []
        claimed = claim_next(
            drive_root, worker_id, tab_pin, gpu, lease_sec, settle,
            tab_index, tab_count, max_ships - res["ships"], res["skipped"], lease_clock=lease_clock,
        )
        if not claimed:
            break
        jid, claim, spec, targets = claimed
        cp = _io_retry(bake.safe_file, dirs["active"], f"{jid}.claim.json", retry_not_found=True)
        hb_path = _hb_path(dirs, jid, claim["nonce"])
        pend = _io_retry(bake.safe_file, dirs["pending"], f"{jid}.json", retry_not_found=True)
        out_dir = _io_retry(bake.safe_file, bakes_root, jid, retry_not_found=True)
        attempt_dir = _io_retry(bake.safe_file, bakes_root, claim["attempt_dir"], retry_not_found=True)
        stop_hb, lost_evt, proc_box, out_log, err = threading.Event(), threading.Event(), [], "", None
        last_beat = list(lease_clock) if len(lease_clock) == 2 else [_iso_ts(claim["heartbeat_utc"]), time.monotonic()]
        seeded = set()
        seeded_snap = {}
        baked_ships = 0
        runner_started = False
        committed = False
        inp = inputs if inputs.is_dir() else None
        hb = threading.Thread(target=_beat, args=(dirs, jid, cp, hb_path, claim, stop_hb, lost_evt, proc_box, last_beat), daemon=True)
        hb.start()
        try:
            try:
                if spec is None:
                    spec, targets = validate_spec(claim.get("spec"), expected_id=jid)
                seeded = _seed_attempt(bakes_root, jid, attempt_dir, spec, targets, tab_pin, inp)
                seeded_snap = _snapshot_seeded(attempt_dir, seeded)
                if lost_evt.is_set() or _lease_expired(last_beat, float(lease_sec)):
                    lost_evt.set()
                    raise _LeaseLost(f"lease expired before launch for {jid}")
                print(f"CLAIM {jid} worker={worker_id} tab={tab_index}/{tab_count} targets={len(targets)}", flush=True)
                cmd = _runner_cmd(attempt_dir, spec, tab_pin, inputs)
                runner_started = True
                out_log = (runner_fn(cmd, spec, attempt_dir) or "") if runner_fn is not None else _run_child(cmd, lost_evt, proc_box)
                if not lost_evt.is_set():
                    try:
                        _verify_retry(bake.verify, attempt_dir, tab_pin, targets, inp,
                                      bake_res=spec["bake_res"], purpose=spec["purpose"], retry_decode=True)
                    except json.JSONDecodeError as exc:
                        raise OSError(f"Uncertain verify decode for {jid}: {exc}") from exc
            except Exception as exc:
                err = exc
            still_seeded = _unchanged_seeded(attempt_dir, seeded_snap) if runner_started and seeded_snap else seeded
            unseeded = len(set(targets) - still_seeded) if targets else 0
            if runner_started and targets:
                if err is None and not lost_evt.is_set():
                    baked_ships = unseeded
                else:
                    try:
                        if attempt_dir.name not in _list_dir_retry(bakes_root, fail_closed=True):
                            baked_ships = 0
                        else:
                            baked_ships = len(
                                {n for n, _ in _folder_verified_ships(
                                    attempt_dir, tab_pin, skip_names=still_seeded, fail_closed=True, fail_on_decode=True)}
                            )
                    except OSError:
                        baked_ships = unseeded
            with _job_lock(dirs, jid, worker_id, lease_sec, wait_sec=5.0) as held:
                def check_owned():
                    _assert_owned(dirs, jid, cp, worker_id, claim["nonce"], last_beat, lease_sec, lost_evt)

                try:
                    check_owned()
                    if not held:
                        raise OSError("claim lock busy")
                    if isinstance(err, _LeaseLost):
                        raise err
                    if err is not None and _is_io_error(err):
                        raise OSError(str(err)) from err
                    if spec is not None and targets and (conflict := _saved_run_conflict(
                            bakes_root, jid, spec, targets, tab_pin, exclude=attempt_dir)):
                        raise OSError(f"saved folder conflict before publish: {conflict}")
                    bucket = "done" if err is None else "failed"
                    receipt = dict(job_id=jid, status=bucket, worker_id=worker_id, nonce=claim["nonce"], gpu=gpu, pin=tab_pin)
                    if err is None:
                        _publish_safe(attempt_dir, out_dir, check_owned=check_owned)
                        try:
                            _verify_retry(bake.verify, out_dir, tab_pin, targets, inp,
                                          bake_res=spec["bake_res"], purpose=spec["purpose"], retry_all_errors=True)
                        except Exception as exc:
                            raise OSError(f"Destination verify failed for {out_dir}: {exc}") from exc
                        receipt.update(spec, pin=tab_pin, out_dir=f"{BAKES_DIR}/{jid}", targets=targets, completed_utc=utc_now())
                    else:
                        saved = _preserve_partial(attempt_dir, out_dir, bakes_root, jid, claim["nonce"], spec, targets, tab_pin, inp,
                                                  check_owned=check_owned)
                        baked_ships = max(baked_ships, len(set(saved) - still_seeded))
                        log_path = _io_retry(bake.safe_file, dirs["failed"], f"{jid}.log", retry_not_found=True)
                        _io_retry(
                            _atomic_bytes_checked, log_path, f"{out_log}\nERROR: {err}\n".encode("utf-8"), check_owned,
                            retry_not_found=True, before_attempt=check_owned,
                        )
                        receipt.update(error=str(err), log=f"failed/{jid}.log", failed_utc=utc_now(), spec=claim.get("spec"))
                        if saved:
                            receipt.update(out_dir=f"{BAKES_DIR}/{jid}", partial_ships=saved)
                    receipt_path = _io_retry(bake.safe_file, dirs[bucket], f"{jid}.json", retry_not_found=True)
                    try:
                        replace_json(receipt_path, receipt, retry_not_found=True, before_attempt=check_owned)
                    except _LeaseLost:
                        cur_rec = None
                        with contextlib.suppress(OSError, ValueError):
                            cur_rec = _io_retry(bake.read, receipt_path, retry_not_found=True)
                        if not (isinstance(cur_rec, dict) and cur_rec.get("worker_id") == worker_id
                                and cur_rec.get("nonce") == claim["nonce"] and cur_rec.get("status") == bucket):
                            raise
                    committed = True
                    stop_hb.set()
                    hb.join()
                    res[bucket].append(jid)
                    res["ships"] += len(targets) if err is None else baked_ships
                    with contextlib.suppress(OSError):
                        if _unlink_claim_if_owned(
                                dirs, jid, cp, worker_id, claim["nonce"], last_beat, lease_sec, allow_terminal=True):
                            _unlink_safe(pend)
                            if not hb_path.is_symlink():
                                _unlink_safe(hb_path)
                            _safe_cleanup_attempts(
                                bakes_root, jid, out_dir, targets, tab_pin,
                                active_dir=dirs["active"],
                                check_can_clean=lambda: not _lease_expired(last_beat, float(lease_sec)),
                            )
                            if hasattr(os, "sync"):
                                os.sync()
                except _LeaseLost:
                    if not committed:
                        res["ships"] += baked_ships
                    print(f"LOST {jid}: lease lost, leaving attempt for successor cleanup", flush=True)
                except Exception as exc:
                    if not _is_io_error(exc, include_not_found=True):
                        raise
                    if not committed:
                        res["ships"] += baked_ships
                    print(f"WARN {jid}: transient error ({exc}), keeping attempt", flush=True)
                    res["skipped"][jid] = f"transient error: {exc}"
                    stop_hb.set()
                    hb.join()
                    if held and _unlink_claim_if_owned(dirs, jid, cp, worker_id, claim["nonce"], last_beat, lease_sec):
                        _unlink_safe(hb_path)
        finally:
            stop_hb.set()
            hb.join()
    print(f"SUMMARY done={len(res['done'])} failed={len(res['failed'])} ships={res['ships']} skipped={len(res['skipped'])}")
    return res


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("--status", "--run", "--dry-run"):
        parser.add_argument(flag, action="store_true")
    cli_opts = (
        ("--drive-root", Path, bake.DRIVE),
        ("--pin", str.lower, ""),
        ("--max-ships", int, 5),
        ("--lease-minutes", int, 90),
        ("--tab-index", int, 1),
        ("--tab-count", int, 1),
    )
    for flag, tp, default in cli_opts:
        parser.add_argument(flag, type=tp, default=default)
    args = parser.parse_args(argv)
    bake.require(args.status != args.run and args.drive_root.is_dir() and args.lease_minutes >= 5, f"Bad queue CLI args: {args.drive_root}")
    if args.status:
        return queue_status(args.drive_root)
    res = run_loop(args.drive_root, args.pin, args.max_ships, args.lease_minutes * 60,
                   dry_run=args.dry_run, tab_index=args.tab_index, tab_count=args.tab_count)
    if res["failed"]:
        sys.exit(f"FAIL {len(res['failed'])} queue job(s) failed: {', '.join(res['failed'])}")


if __name__ == "__main__":
    try:
        main()
    except (*bake.ERRORS, CalledProcessError, RuntimeError) as exc:
        sys.exit(f"FAIL {exc}")
