"""Fail-closed Gate #9 subset-manifest staging verifier, runner, log scanner, and VDC2 checker."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
from typing import Any, Iterable, Mapping, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_PROJECT_DIR = (REPO_ROOT / "godot").resolve()
CODE_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_-]*$")
HEX64_RE = re.compile(r"^[0-9a-fA-F]{64}$")
ASSET_SUFFIXES = frozenset({".glb", ".png", ".jpg", ".jpeg", ".webp"})
SKIP_SUFFIXES = frozenset({".import", ".uid", ".tmp", ".bak"})
FACTION_TO_STEM = {
    "sunward": "voidsworn", "voidsworn": "voidsworn", "meridian": "hegemony", "hegemony": "hegemony",
    "hullbreakers": "corsair", "corsair": "corsair", "glasswrights": "ithar", "ithar": "ithar",
    "eclipse": "deathless", "deathless": "deathless", "chorus": "chorus",
}
SHIELDED_STEMS = frozenset({"voidsworn", "hegemony", "corsair", "ithar"})
ALL_STEMS = SHIELDED_STEMS | frozenset({"chorus", "deathless"})
GODOT_ERROR_TOKENS = (
    "SCRIPT ERROR:", "Parse Error:", "Compile Error:", "ERROR: Failed to load script",
    "Failed to load script", "[assets] ships incomplete:", "imports failed this run:",
)
VDC2_CHECKSUM_BYTES, VDC2_MAGIC, VDC2_HEADER_BYTES = 32, b"VDC2", 16
VDC2_PAYLOAD_OFFSET = VDC2_CHECKSUM_BYTES + VDC2_HEADER_BYTES
VDC2_COMP_MODE_ZSTD, VDC2_MAX_BYTES, ZSTD_FRAME_MAGIC = 2, 512 * 1024 * 1024, b"\x28\xb5\x2f\xfd"


def sha256_file(path: Path) -> str:
    with path.open("rb") as fh:
        return hashlib.file_digest(fh, "sha256").hexdigest()


def _read_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def _write_json(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")


def _pos_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 1


def _is_within(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


def _companion_glbs(code: str) -> frozenset[str]:
    return frozenset({f"{code}_damage.glb", f"{code}_wreck.glb"})


def _validate_codes(codes: Iterable[str]) -> list[str]:
    result, seen = [], set()
    for raw in codes:
        code = str(raw).strip()
        if not code or not CODE_RE.fullmatch(code):
            raise ValueError(f"invalid ship code: {raw!r}")
        if code in seen:
            raise ValueError(f"duplicate ship code: {code}")
        seen.add(code)
        result.append(code)
    if not result:
        raise ValueError("requested ship code list must not be empty")
    return result


def faction_stem(faction: str) -> str:
    return FACTION_TO_STEM.get(str(faction or "").strip().lower(), "")


def expected_bake_flags(code: str, spec: Mapping[str, Any], env: Mapping[str, str] | None = None) -> dict[str, Any]:
    """Mirror godot/render/build_assets.gd:_ship_bake_spec (1131-1164) and _bake_ship_lods (2346-2349)."""
    fac, cls = str(spec.get("faction", "") or "").strip(), str(spec.get("cls", "") or "").strip()
    wing_role, env_map = str(spec.get("wing_role", "") or "").strip(), env or {}
    look_v4, shield_v4 = env_map.get("VS_BAKE_LOOK_V4", "1") != "0", env_map.get("VS_BAKE_SHIELDS_V4", "1") != "0"
    stem = faction_stem(fac)
    if not fac:
        return {"bake_look": False, "bake_shield": False, "fit_detail": False, "expect_lods": False, "stem": ""}
    if code.startswith("station_") or code in ("O1_37", "O3_11") or cls.lower() in ("station", "beacon"):
        return {"bake_look": False, "bake_shield": False, "fit_detail": False, "expect_lods": False, "stem": stem}
    if cls == "Squadron":
        return {"bake_look": look_v4 and bool(wing_role), "bake_shield": False, "fit_detail": False, "expect_lods": True, "stem": stem}
    return {"bake_look": look_v4, "bake_shield": shield_v4 and (stem in SHIELDED_STEMS), "fit_detail": True, "expect_lods": bool(cls), "stem": stem}


def _resolve_project_dir(project_dir: str | Path | None, live_ships: Path | None, live_manifest_path: str | Path | None) -> Path:
    if project_dir is not None:
        return Path(project_dir).resolve()
    if live_ships is not None and live_ships.name == "ships" and live_ships.parent.name == "assets":
        return live_ships.parent.parent.resolve()
    if live_manifest_path is not None:
        mp = Path(live_manifest_path).resolve()
        if mp.parent.name == "ships" and mp.parent.parent.name == "assets":
            return mp.parent.parent.parent.resolve()
    return DEFAULT_PROJECT_DIR


def build_assets_command(
    godot_exe: str | Path | Sequence[str | Path], project_dir: str | Path,
    subset_ships_dir: str | Path, fresh_gen_dir: str | Path, *, force: bool = False,
) -> list[str]:
    """Construct an isolated build_assets.gd command using --ships-only, never --only-codes on shared gen/."""
    proj, subset, gen = Path(project_dir).resolve(), Path(subset_ships_dir).resolve(), Path(fresh_gen_dir).resolve()
    for protected in {proj, DEFAULT_PROJECT_DIR}:
        if _is_within(gen, protected / "gen"):
            raise ValueError(f"staging --gen must not target live gen directory: {gen}")
        if _is_within(subset, protected / "assets" / "ships"):
            raise ValueError(f"staging --ships must not target live assets/ships directory: {subset}")
    exe_tokens = [str(godot_exe)] if isinstance(godot_exe, (str, Path)) else [str(t) for t in godot_exe]
    if not exe_tokens:
        raise ValueError("godot_exe must not be empty")
    cmd = [*exe_tokens, "--headless", "--path", str(proj), "--script", "res://render/build_assets.gd", "--", "--ships-only", "--ships", subset.as_posix(), "--gen", gen.as_posix()]
    return [*cmd, "--force"] if force else cmd


def _normalize_file_table(raw: Any, label: str, errors: list[str]) -> dict[str, tuple[str, int | None]]:
    out: dict[str, tuple[str, int | None]] = {}
    if not isinstance(raw, Mapping) or not raw:
        errors.append(f"{label}: files table must be a non-empty mapping")
        return out
    for name, meta in raw.items():
        if not isinstance(name, str) or "/" in name or "\\" in name or name in (".", ".."):
            errors.append(f"{label}: invalid filename {name!r}")
            continue
        if isinstance(meta, str):
            digest, size = meta, None
        elif isinstance(meta, Mapping) and isinstance(meta.get("sha256"), str):
            digest, size = meta["sha256"], meta.get("bytes")
            if size is not None and (isinstance(size, bool) or not isinstance(size, int) or size < 0):
                errors.append(f"{label}: invalid byte count for {name}")
                continue
        else:
            errors.append(f"{label}: missing sha256 entry for {name}")
            continue
        if not HEX64_RE.fullmatch(digest):
            errors.append(f"{label}: invalid sha256 for {name}: {digest!r}")
            continue
        out[name] = (digest.lower(), size)
    return out


def _check_disk_hashes(ship_dir: Path, table: Mapping[str, tuple[str, int | None]], label: str, errors: list[str]) -> None:
    for name, (expected_sha, expected_bytes) in sorted(table.items()):
        path = ship_dir / name
        if not path.is_file():
            errors.append(f"{label}: missing file on disk: {name}")
            continue
        actual_sha = sha256_file(path)
        if actual_sha != expected_sha:
            errors.append(f"{label}: sha256 mismatch for {name} (expected {expected_sha}, disk {actual_sha})")
        if expected_bytes is not None and path.stat().st_size != expected_bytes:
            errors.append(f"{label}: byte size mismatch for {name} (expected {expected_bytes}, disk {path.stat().st_size})")


def _check_listed_sidecar(
    folder: Path, raw_files: Any, label: str, ref_shas: Mapping[str, str] | None, known: set[str], errors: list[str]
) -> None:
    tbl = _normalize_file_table(raw_files, label, errors)
    _check_disk_hashes(folder, tbl, label, errors)
    known.update(tbl)
    if ref_shas is not None and tbl and {k: v[0] for k, v in tbl.items()} != ref_shas:
        errors.append(f"{label}: files SHA-256 map disagrees with subset manifest")


def _find_unlisted_leftovers(ship_dir: Path, code: str, listed_names: Iterable[str]) -> list[str]:
    if not ship_dir.is_dir():
        return []
    allowed = set(listed_names) | _companion_glbs(code)
    return sorted(p.name for p in ship_dir.iterdir() if p.is_file() and p.suffix.lower() in ASSET_SUFFIXES and p.name not in allowed)


def verify_sidecars(
    ship_dir: str | Path, code: str, *, expected_files: Mapping[str, Any] | None = None,
    expected_companions: Mapping[str, Any] | None = None, expected_sidecar_hashes: Mapping[str, Any] | None = None,
    expected_meta: Mapping[str, str] | None = None, require_sidecars: bool = False,
) -> dict[str, Any]:
    """Verify listed asset, companion GLB, and sidecar JSON SHA-256 parity on disk."""
    folder, errors, warnings, checked = Path(ship_dir), [], [], []
    ref_table = _normalize_file_table(expected_files, f"{code} manifest files", errors) if expected_files is not None else None
    if ref_table:
        _check_disk_hashes(folder, ref_table, f"{code} manifest files", errors)
    if expected_companions:
        _check_disk_hashes(folder, _normalize_file_table(expected_companions, f"{code} companion glbs", errors), f"{code} companion glbs", errors)
    if expected_sidecar_hashes:
        _check_disk_hashes(folder, _normalize_file_table(expected_sidecar_hashes, f"{code} sidecar digests", errors), f"{code} sidecar digests", errors)

    ref_shas = {k: v[0] for k, v in ref_table.items()} if ref_table else None
    known: set[str] = set(ref_table) if ref_table else set()
    for name in ("manifest_entry.json", f"{code}_check.json", f"{code}_export.json"):
        path = folder / name
        if not path.is_file():
            if require_sidecars:
                errors.append(f"{code}: missing required sidecar {name}")
            continue
        checked.append(name)
        try:
            doc = _read_json(path)
        except (OSError, json.JSONDecodeError) as exc:
            errors.append(f"{code}: unreadable sidecar {name}: {exc}")
            continue
        if not isinstance(doc, dict):
            errors.append(f"{code}: sidecar {name} must be a JSON object")
            continue
        if name == "manifest_entry.json":
            _check_listed_sidecar(folder, doc.get("files"), f"{code}/{name}", ref_shas, known, errors)
            if expected_meta:
                if doc.get("faction") and faction_stem(doc["faction"]) != faction_stem(expected_meta.get("faction", "")):
                    errors.append(f"{code}/{name}: faction disagrees with subset manifest")
                if doc.get("cls") and str(doc["cls"]).strip() != expected_meta.get("cls", ""):
                    errors.append(f"{code}/{name}: cls disagrees with subset manifest")
        elif name == f"{code}_export.json":
            if "code" in doc and doc["code"] != code:
                errors.append(f"{code}/{name}: code mismatch ({doc['code']!r} != {code!r})")
            _check_listed_sidecar(folder, doc.get("files"), f"{code}/{name}", ref_shas, known, errors)
            if isinstance(doc.get("manifest"), dict) and "files" in doc["manifest"]:
                _check_listed_sidecar(folder, doc["manifest"].get("files"), f"{code}/{name} manifest", ref_shas, known, errors)
        else:
            if doc.get("ok") is not True:
                errors.append(f"{code}/{name}: check report ok must be True (got {doc.get('ok')!r})")
            if doc.get("problems"):
                errors.append(f"{code}/{name}: check report has {len(doc['problems'])} problem(s)")
            if "files" in doc:
                _check_disk_hashes(folder, _normalize_file_table(doc.get("files"), f"{code}/{name}", errors), f"{code}/{name}", errors)
            if "glb_sha256" in doc:
                glb = folder / f"{code}.glb"
                if not glb.is_file() or sha256_file(glb) != str(doc["glb_sha256"]).lower():
                    errors.append(f"{code}/{name}: glb_sha256 mismatches {code}.glb on disk")

    leftovers = _find_unlisted_leftovers(folder, code, known) if known else []
    if leftovers:
        warnings.append(f"{code}: unlisted leftover asset(s) on disk: {', '.join(leftovers)}")
    return {"ok": not errors, "code": code, "checked_sidecars": checked, "unlisted_leftovers": leftovers, "warnings": warnings, "errors": errors}


def _resolve_candidate_map(codes: list[str], candidate_dirs: Mapping[str, str | Path] | str | Path | None) -> dict[str, Path]:
    if candidate_dirs is None:
        return {}
    if isinstance(candidate_dirs, Mapping):
        return {str(k): Path(v) for k, v in candidate_dirs.items()}
    root = Path(candidate_dirs)
    return {code: root / code for code in codes if (root / code).is_dir()}


def _resolve_ship_meta(code: str, live_row: Mapping[str, Any], src_dir: Path) -> tuple[str, str, str, Mapping[str, Any]]:
    entry: Mapping[str, Any] = {}
    if (src_dir / "manifest_entry.json").is_file():
        loaded = _read_json(src_dir / "manifest_entry.json")
        if not isinstance(loaded, dict):
            raise ValueError(f"{code}: manifest_entry.json must be a JSON object")
        entry = loaded
    live_fac, cand_fac = str(live_row.get("faction", "") or "").strip(), str(entry.get("faction", "") or "").strip()
    if live_fac and cand_fac and faction_stem(live_fac) != faction_stem(cand_fac):
        raise ValueError(f"{code}: faction mismatch between live ({live_fac}) and candidate ({cand_fac})")
    fac = cand_fac or live_fac
    if not fac or faction_stem(fac) not in ALL_STEMS:
        raise ValueError(f"{code}: missing or unknown faction ({fac!r})")
    live_cls, cand_cls = str(live_row.get("cls", "") or "").strip(), str(entry.get("cls", "") or "").strip()
    if live_cls and cand_cls and live_cls != cand_cls:
        raise ValueError(f"{code}: cls mismatch between live ({live_cls}) and candidate ({cand_cls})")
    cls = cand_cls or live_cls
    if not cls:
        raise ValueError(f"{code}: missing cls metadata (build_assets.gd would skip class LOD scaling)")
    return fac, cls, str(entry.get("wing_role") or live_row.get("wing_role") or "").strip(), entry


def _collect_authoritative_files(
    code: str, src_dir: Path, entry: Mapping[str, Any], live_row: Mapping[str, Any], from_cand: bool
) -> tuple[dict[str, dict[str, Any]], dict[str, dict[str, Any]], list[str]]:
    """Build verified files table from manifest_entry/export/live manifest without breaking on companions or leftovers."""
    raw_listed: Any = None
    if isinstance(entry.get("files"), Mapping) and entry["files"]:
        raw_listed = entry["files"]
    elif (src_dir / f"{code}_export.json").is_file():
        exp = _read_json(src_dir / f"{code}_export.json")
        if isinstance(exp, dict) and isinstance(exp.get("files"), Mapping) and exp["files"]:
            raw_listed = exp["files"]
    elif not from_cand and isinstance(live_row.get("files"), Mapping) and live_row["files"]:
        raw_listed = live_row["files"]

    if raw_listed is not None:
        errs: list[str] = []
        tbl = _normalize_file_table(raw_listed, f"{code} listed files", errs)
        _check_disk_hashes(src_dir, tbl, f"{code} listed files", errs)
        if errs:
            raise ValueError("; ".join(errs))
        if f"{code}.glb" not in tbl:
            raise ValueError(f"{code}: listed files table is missing {code}.glb")
        files = {name: {"bytes": (src_dir / name).stat().st_size, "sha256": sha} for name, (sha, _) in sorted(tbl.items())}
    else:
        comp_set = _companion_glbs(code)
        files = {p.name: {"bytes": p.stat().st_size, "sha256": sha256_file(p)} for p in sorted(src_dir.iterdir()) if p.is_file() and p.suffix.lower() in ASSET_SUFFIXES and p.name not in comp_set}
        if f"{code}.glb" not in files:
            raise ValueError(f"{code}: missing {code}.glb in {src_dir}")

    companions = {n: {"bytes": (src_dir / n).stat().st_size, "sha256": sha256_file(src_dir / n)} for n in sorted(_companion_glbs(code)) if (src_dir / n).is_file() and n not in files}
    return files, companions, _find_unlisted_leftovers(src_dir, code, files.keys())


def prepare_subset_root(
    codes: Iterable[str], live_ships_dir: str | Path | None, candidate_dirs: Mapping[str, str | Path] | str | Path | None,
    live_manifest_path: str | Path | None, out_root: str | Path, *, godot_exe: str | Path | Sequence[str | Path] = "godot",
    project_dir: str | Path | None = None, force: bool = False, require_sidecars: bool = False,
) -> dict[str, Any]:
    """Build an isolated subset --ships root with valid manifest.json and fresh --gen dir."""
    ship_codes = _validate_codes(codes)
    cand_map = _resolve_candidate_map(ship_codes, candidate_dirs)
    live_ships = Path(live_ships_dir).resolve() if live_ships_dir is not None else None
    live_meta: dict[str, Any] = {}
    if live_manifest_path is not None:
        lm = _read_json(Path(live_manifest_path))
        if not isinstance(lm, dict) or not isinstance(lm.get("ships"), dict):
            raise ValueError(f"invalid live manifest: {live_manifest_path}")
        live_meta = lm["ships"]

    out = Path(out_root).resolve()
    subset_ships, fresh_gen = out / "ships", out / "gen"
    for target in (subset_ships, fresh_gen):
        if target.exists() and any(target.iterdir()):
            raise ValueError(f"staging directory must be empty: {target}")
    if live_ships is not None and _is_within(subset_ships, live_ships):
        raise ValueError(f"subset --ships root must not target live ships dir: {live_ships}")

    resolved_project = _resolve_project_dir(project_dir, live_ships, live_manifest_path)
    cmd = build_assets_command(godot_exe, resolved_project, subset_ships, fresh_gen, force=force)

    planned, unlisted_leftovers, warnings = [], {}, []
    for code in ship_codes:
        from_cand = code in cand_map
        src_dir = cand_map[code].resolve() if from_cand else (live_ships / code if live_ships else None)
        if src_dir is None or not src_dir.is_dir() or not (src_dir / f"{code}.glb").is_file():
            raise ValueError(f"{code}: missing source folder or {code}.glb")
        live_row = live_meta.get(code, {}) if isinstance(live_meta.get(code), dict) else {}
        fac, cls, wing_role, entry = _resolve_ship_meta(code, live_row, src_dir)
        files, companions, leftovers = _collect_authoritative_files(code, src_dir, entry, live_row, from_cand)
        if not from_cand and isinstance(live_row.get("files"), dict) and live_row["files"]:
            lerrs: list[str] = []
            _check_disk_hashes(src_dir, _normalize_file_table(live_row["files"], f"{code} live manifest", lerrs), f"{code} live manifest", lerrs)
            if lerrs:
                raise ValueError("; ".join(lerrs))
        sc = verify_sidecars(src_dir, code, expected_files=files, expected_companions=companions, expected_meta={"faction": fac, "cls": cls}, require_sidecars=require_sidecars)
        if not sc["ok"]:
            raise ValueError("; ".join(sc["errors"]))
        if leftovers:
            unlisted_leftovers[code] = leftovers
            warnings.append(f"{code}: skipped unlisted leftover asset(s) during staging: {', '.join(leftovers)}")
        planned.append((code, src_dir, fac, cls, wing_role, files, companions))

    subset_ships.mkdir(parents=True, exist_ok=True)
    fresh_gen.mkdir(parents=True, exist_ok=True)
    subset_manifest_ships: dict[str, Any] = {}
    for code, src_dir, fac, cls, wing_role, files, companions in planned:
        dest_dir = subset_ships / code
        dest_dir.mkdir(parents=True, exist_ok=True)
        sidecars, sidecar_names = {}, {"manifest_entry.json", f"{code}_check.json", f"{code}_export.json"}
        for name in sorted(set(files) | set(companions) | sidecar_names | {f"{code}_destruct_v2.json"}):
            src = src_dir / name
            if not src.is_file() or src.suffix.lower() in SKIP_SUFFIXES:
                continue
            dst = dest_dir / name
            shutil.copy2(src, dst)
            copied_sha = sha256_file(dst)
            expected_sha = files[name]["sha256"] if name in files else (companions[name]["sha256"] if name in companions else None)
            if expected_sha is not None and copied_sha != expected_sha:
                raise ValueError(f"{code}: copy verification failed for {name}")
            if name in sidecar_names:
                sidecars[name] = {"bytes": dst.stat().st_size, "sha256": copied_sha}
        row: dict[str, Any] = {"faction": fac, "cls": cls, "files": files}
        if wing_role:
            row["wing_role"] = wing_role
        if companions:
            row["companions"] = companions
        if sidecars:
            row["sidecars"] = sidecars
        subset_manifest_ships[code] = row

    subset_manifest_path = subset_ships / "manifest.json"
    _write_json(subset_manifest_path, {"note": "Isolated Gate #9 subset manifest generated by tools/pc/gate9_verify.py", "ships": subset_manifest_ships})
    return {
        "ok": True, "codes": ship_codes, "subset_ships_dir": str(subset_ships), "subset_manifest_path": str(subset_manifest_path),
        "fresh_gen_dir": str(fresh_gen), "project_dir": str(resolved_project), "command": cmd,
        "unlisted_leftovers": unlisted_leftovers, "warnings": warnings,
    }


def scan_godot_log(text: str, exit_code: int, *, required_marker: str | None = None) -> dict[str, Any]:
    """Fail closed on nonzero exit code or any script/parse/compile/load error line in Godot output."""
    errors, matched = [], []
    if int(exit_code) != 0:
        errors.append(f"Godot exited with nonzero exit code {exit_code}")
    for line_no, line in enumerate(str(text).splitlines(), start=1):
        hit = next((tok for tok in GODOT_ERROR_TOKENS if tok in line), None)
        if hit is not None:
            matched.append(f"line {line_no}: {line.strip()}")
            errors.append(f"Godot log matched forbidden error token {hit!r} at line {line_no}")
    if required_marker and required_marker not in text:
        errors.append(f"Godot log missing required marker {required_marker!r}")
    return {"ok": not errors, "exit_code": int(exit_code), "errors": errors, "matched_lines": matched}


def _check_gen_path_local(raw_path: str, expected_rel: str, gen_root: Path, label: str, errors: list[str]) -> None:
    norm = raw_path.replace("\\", "/").strip()
    if not norm or not norm.endswith(expected_rel):
        errors.append(f"{label} invalid ({raw_path!r}; expected .../{expected_rel})")
        return
    if not norm.startswith(("res://", "user://")):
        p = Path(raw_path)
        if p.is_absolute() and not _is_within(p, gen_root):
            errors.append(f"{label} points outside gen root {gen_root}: {raw_path!r} (staged .scn leak)")


def verify_gen_manifest(
    gen_manifest_path: str | Path, subset_manifest_path: str | Path, requested_codes: Iterable[str],
    *, env: Mapping[str, str] | None = None, require_sidecars: bool = False, require_scene_files: bool = True,
) -> dict[str, Any]:
    """Verify exact code coverage, look_bake, non-skipped shields, LODs, on-disk .scn/.res outputs, and sidecars."""
    try:
        req_set = set(_validate_codes(requested_codes))
        gen_path, sub_path = Path(gen_manifest_path), Path(subset_manifest_path)
        gen_doc, sub_doc = _read_json(gen_path), _read_json(sub_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        return {"ok": False, "errors": [str(exc)]}
    if not isinstance(gen_doc, dict) or not isinstance(gen_doc.get("ships"), dict):
        return {"ok": False, "errors": ["gen manifest missing top-level 'ships' object"]}
    if not isinstance(sub_doc, dict) or not isinstance(sub_doc.get("ships"), dict):
        return {"ok": False, "errors": ["subset manifest missing top-level 'ships' object"]}

    errors, warnings = [], []
    if gen_doc.get("import_failures"):
        errors.append(f"gen manifest recorded import_failures: {gen_doc['import_failures']}")
    if gen_doc.get("next_ship"):
        errors.append(f"gen manifest is incomplete (next_ship={gen_doc['next_ship']!r})")

    gen_ships, sub_ships = gen_doc["ships"], sub_doc["ships"]
    for label, actual in (("subset manifest", set(sub_ships)), ("gen manifest", set(gen_ships))):
        if req_set - actual:
            errors.append(f"{label} missing requested code(s): {', '.join(sorted(req_set - actual))}")
        if actual - req_set:
            errors.append(f"{label} has unexpected extra code(s): {', '.join(sorted(actual - req_set))}")

    subset_root, gen_root, per_ship = sub_path.parent.resolve(), gen_path.parent.resolve(), {}
    for code in sorted(req_set):
        srow, grow = sub_ships.get(code), gen_ships.get(code)
        if not isinstance(srow, dict) or not isinstance(grow, dict):
            continue
        fac, cls = str(srow.get("faction", "") or "").strip(), str(srow.get("cls", "") or "").strip()
        if not fac or faction_stem(fac) not in ALL_STEMS:
            errors.append(f"{code}: subset manifest has missing or unknown faction ({fac!r})")
        if not cls:
            errors.append(f"{code}: subset manifest missing cls (class LOD scaling disabled)")
        files_map = srow.get("files")
        if not isinstance(files_map, dict) or f"{code}.glb" not in files_map:
            errors.append(f"{code}: subset manifest missing verified files entry for {code}.glb")
        else:
            sc = verify_sidecars(subset_root / code, code, expected_files=files_map, expected_companions=srow.get("companions"), expected_sidecar_hashes=srow.get("sidecars"), expected_meta={"faction": fac, "cls": cls}, require_sidecars=require_sidecars)
            errors.extend(sc["errors"])
            warnings.extend(sc["warnings"])

        flags = expected_bake_flags(code, srow, env=env)
        if not _pos_int(grow.get("v")):
            errors.append(f"{code}: gen row version v={grow.get('v')!r} indicates failed or stale import")
        _check_gen_path_local(str(grow.get("res", "") or ""), f"ships/{code}.scn", gen_root, f"{code}: gen row res path", errors)
        if flags["expect_lods"] and not _pos_int(grow.get("lod_v")):
            errors.append(f"{code}: gen row missing lod_v >= 1")
        look_sig = grow.get("look_bake")
        if flags["bake_look"] and (not isinstance(look_sig, str) or not look_sig.strip()):
            errors.append(f"{code}: missing look_bake in gen manifest (faction={fac}, cls={cls})")
        if grow.get("shield_skipped"):
            errors.append(f"{code}: gen manifest reports shield_skipped=true (runtime fallback)")
        if flags["bake_shield"]:
            _check_gen_path_local(str(grow.get("shield", "") or ""), f"shields/{code}.res", gen_root, f"{code}: shielded ship shield path", errors)
        if require_scene_files:
            if not (gen_root / "ships" / f"{code}.scn").is_file() or (gen_root / "ships" / f"{code}.scn").stat().st_size <= 0:
                errors.append(f"{code}: missing or empty staged scene file ships/{code}.scn")
            if flags["bake_shield"] and (not (gen_root / "shields" / f"{code}.res").is_file() or (gen_root / "shields" / f"{code}.res").stat().st_size <= 0):
                errors.append(f"{code}: missing or empty staged shield file shields/{code}.res")
            for kind in ("damage", "wreck"):
                if (subset_root / code / f"{code}_{kind}.glb").is_file():
                    comp_scn = gen_root / kind / f"{code}_{kind}.scn"
                    if not str(grow.get(kind, "") or "").strip() or not comp_scn.is_file() or comp_scn.stat().st_size <= 0:
                        errors.append(f"{code}: companion {code}_{kind}.glb missing built {kind}/{code}_{kind}.scn")
        per_ship[code] = {
            "faction": fac, "cls": cls, "expect_look": flags["bake_look"], "expect_shield": flags["bake_shield"],
            "has_look_bake": isinstance(look_sig, str) and bool(look_sig.strip()),
            "has_shield": isinstance(grow.get("shield"), str) and bool(grow["shield"].strip()),
            "shield_skipped": bool(grow.get("shield_skipped")),
        }
    return {"ok": not errors, "requested_codes": sorted(req_set), "gen_codes": sorted(gen_ships), "ships": per_ship, "warnings": warnings, "errors": errors}


def cold_cut_env(base_env: Mapping[str, str] | None = None) -> dict[str, str]:
    out = dict(os.environ if base_env is None else base_env)
    out["VS_DEATH_CUT_DISK"] = "0"
    return out


def verify_vdc2_file(
    path: str | Path, *, key: str | None = None, expected_mode: int = VDC2_COMP_MODE_ZSTD,
    max_bytes: int = VDC2_MAX_BYTES, require_zstd_magic: bool = False,
) -> dict[str, Any]:
    """Verify a death-cut cache .bin entry matching godot/fx/fx_death_cut_cache.gd on-disk layout."""
    file_path, resolved_key = Path(path), (Path(path).stem if key is None else str(key))
    if not file_path.is_file():
        return {"ok": False, "path": str(file_path), "errors": [f"VDC2 file not found: {file_path}"]}
    data, errors = file_path.read_bytes(), []
    if len(data) >= 4 and data[:4] == VDC2_MAGIC and (len(data) < 36 or data[32:36] != VDC2_MAGIC):
        errors.append("VDC2 magic found at offset 0 instead of offset 32 (missing 32-byte keyed SHA-256 checksum)")
    if len(data) <= VDC2_PAYLOAD_OFFSET:
        errors.append(f"VDC2 file too small ({len(data)} bytes; need > {VDC2_PAYLOAD_OFFSET})")
        return {"ok": False, "path": str(file_path), "key": resolved_key, "errors": errors}
    if len(data) > max_bytes:
        errors.append(f"VDC2 file exceeds max_bytes ({len(data)} > {max_bytes})")
    if not HEX64_RE.fullmatch(resolved_key):
        errors.append(f"VDC2 key must be 64 hex characters: {resolved_key!r}")

    payload = data[VDC2_CHECKSUM_BYTES:]
    checksum_ok = data[:VDC2_CHECKSUM_BYTES] == hashlib.sha256(resolved_key.encode("ascii") + payload).digest()
    if not checksum_ok:
        errors.append("VDC2 keyed SHA-256 checksum mismatch")
    magic = data[32:36]
    mode, orig_size = struct.unpack_from("<Iq", data, 36)
    compressed = data[VDC2_PAYLOAD_OFFSET:]
    if magic != VDC2_MAGIC:
        errors.append(f"VDC2 magic mismatch at offset 32: expected {VDC2_MAGIC!r}, got {magic!r}")
    if mode != expected_mode:
        errors.append(f"VDC2 compression mode mismatch at offset 36: expected {expected_mode}, got {mode}")
    if orig_size <= 0 or orig_size > max_bytes:
        errors.append(f"VDC2 orig_size out of bounds at offset 40: {orig_size}")
    zstd_magic = compressed[:4] == ZSTD_FRAME_MAGIC
    if require_zstd_magic and not zstd_magic:
        errors.append(f"VDC2 payload at offset 48 missing ZSTD frame magic ({compressed[:4].hex()})")
    return {
        "ok": not errors, "path": str(file_path), "key": resolved_key, "checksum_ok": checksum_ok,
        "magic": magic.decode("latin1"), "mode": mode, "orig_size": orig_size,
        "compressed_bytes": len(compressed), "zstd_magic": zstd_magic, "errors": errors,
    }


def verify_vdc2_dir(
    cache_dir: str | Path, *, cold_cut: bool | None = None, env: Mapping[str, str] | None = None,
    min_entries: int = 1, require_zstd_magic: bool = False,
) -> dict[str, Any]:
    """Verify a death_cuts cache folder in warm mode or VS_DEATH_CUT_DISK=0 cold-cut proof mode."""
    folder, env_map = Path(cache_dir), (os.environ if env is None else env)
    is_cold = (env_map.get("VS_DEATH_CUT_DISK") == "0") if cold_cut is None else bool(cold_cut)
    errors: list[str] = []
    if is_cold:
        if folder.exists() and not folder.is_dir():
            errors.append(f"VS_DEATH_CUT_DISK=0 cold-cut target is not a directory: {folder}")
        elif not folder.exists() and not folder.parent.is_dir():
            errors.append(f"VS_DEATH_CUT_DISK=0 cold-cut path and parent directory do not exist: {folder}")
        bins = sorted(folder.glob("*.bin")) if folder.is_dir() else []
        if bins:
            errors.append(f"VS_DEATH_CUT_DISK=0 cold-cut proof expected 0 .bin entries, found {len(bins)}")
        return {"ok": not errors, "mode": "cold_cut", "vs_death_cut_disk": "0", "cache_dir": str(folder), "dir_exists": folder.is_dir(), "entries": [], "errors": errors}
    if not folder.is_dir():
        return {"ok": False, "mode": "warm_cache", "vs_death_cut_disk": "1", "cache_dir": str(folder), "entries": [], "errors": [f"VDC2 cache directory not found: {folder}"]}
    bins = sorted(folder.glob("*.bin"))
    if len(bins) < min_entries:
        errors.append(f"expected at least {min_entries} VDC2 .bin entry, found {len(bins)}")
    entries = [verify_vdc2_file(p, require_zstd_magic=require_zstd_magic) for p in bins]
    for entry in entries:
        if not entry["ok"]:
            errors.extend(f"{Path(entry['path']).name}: {err}" for err in entry["errors"])
    return {"ok": not errors, "mode": "warm_cache", "vs_death_cut_disk": "1", "cache_dir": str(folder), "entries": entries, "errors": errors}


def _verify_vdc2_target(target: str | Path, *, cold_cut: bool = False, require_zstd_magic: bool = False) -> dict[str, Any]:
    vt = Path(target)
    if cold_cut or vt.is_dir():
        return verify_vdc2_dir(vt, cold_cut=True if cold_cut else None, require_zstd_magic=require_zstd_magic)
    return verify_vdc2_file(vt, require_zstd_magic=require_zstd_magic)


def run_gate9_build(
    codes: Iterable[str], live_ships_dir: str | Path | None, candidate_dirs: Mapping[str, str | Path] | str | Path | None,
    live_manifest_path: str | Path | None, out_root: str | Path, *, godot_exe: str | Path | Sequence[str | Path] = "godot",
    project_dir: str | Path | None = None, force: bool = False, require_sidecars: bool = False,
    require_scene_files: bool = True, vdc2_target: str | Path | None = None, cold_cut: bool = False,
    env: Mapping[str, str] | None = None, timeout: float | None = None,
) -> dict[str, Any]:
    """Prepare isolated subset root, execute build_assets.gd via subprocess, and verify log + gen + VDC2."""
    prep = prepare_subset_root(codes, live_ships_dir, candidate_dirs, live_manifest_path, out_root, godot_exe=godot_exe, project_dir=project_dir, force=force, require_sidecars=require_sidecars)
    run_env = dict(os.environ if env is None else env)
    if cold_cut:
        run_env["VS_DEATH_CUT_DISK"] = "0"
    proc = subprocess.run(prep["command"], capture_output=True, text=True, encoding="utf-8", errors="replace", env=run_env, timeout=timeout)
    combined = (proc.stdout or "") + ("\n" if proc.stdout and proc.stderr and not proc.stdout.endswith("\n") else "") + (proc.stderr or "")
    log_path = Path(out_root).resolve() / "build_assets.log"
    log_path.write_text(combined, encoding="utf-8", newline="\n")
    log_r = scan_godot_log(combined, proc.returncode, required_marker="[assets] ships refreshed:")
    gen_r = verify_gen_manifest(Path(prep["fresh_gen_dir"]) / "manifest.json", prep["subset_manifest_path"], prep["codes"], env=env, require_sidecars=require_sidecars, require_scene_files=require_scene_files)
    vdc_r = _verify_vdc2_target(vdc2_target, cold_cut=cold_cut) if vdc2_target is not None else None
    errs = [*log_r["errors"], *gen_r["errors"], *(vdc_r["errors"] if vdc_r else [])]
    return {"ok": not errs, "returncode": proc.returncode, "log_path": str(log_path), "prepare": prep, "log": log_r, "gen": gen_r, "vdc2": vdc_r, "errors": errs}


def _parse_codes_arg(raw: str) -> list[str]:
    return [part.strip() for part in raw.split(",") if part.strip()]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Gate #9 subset-manifest staging verifier, runner, and VDC2 checker")
    sub = parser.add_subparsers(dest="cmd", required=True)
    for name in ("prepare", "run"):
        p = sub.add_parser(name)
        for flag, kw in (("--codes", {"required": True}), ("--live-ships", {}), ("--candidate-dir", {}), ("--live-manifest", {}), ("--out-root", {"required": True}), ("--godot-exe", {"default": "godot"}), ("--project-dir", {}), ("--force", {"action": "store_true"}), ("--require-sidecars", {"action": "store_true"})):
            p.add_argument(flag, **kw)
        if name == "run":
            for flag, kw in (("--skip-scene-files", {"action": "store_true"}), ("--vdc2", {}), ("--cold-cut", {"action": "store_true"}), ("--timeout", {"type": float})):
                p.add_argument(flag, **kw)
    for name, flags in (
        ("scan-log", (("--log", {"required": True}), ("--exit-code", {"type": int, "required": True}), ("--required-marker", {}))),
        ("verify-gen", (("--gen-manifest", {"required": True}), ("--subset-manifest", {"required": True}), ("--codes", {"required": True}), ("--require-sidecars", {"action": "store_true"}), ("--skip-scene-files", {"action": "store_true"}))),
        ("verify-vdc2", (("target", {}), ("--cold-cut", {"action": "store_true"}), ("--require-zstd-magic", {"action": "store_true"}))),
        ("verify-all", (("--log", {"required": True}), ("--exit-code", {"type": int, "required": True}), ("--required-marker", {}), ("--gen-manifest", {"required": True}), ("--subset-manifest", {"required": True}), ("--codes", {"required": True}), ("--vdc2", {}), ("--skip-vdc2", {"action": "store_true"}), ("--cold-cut", {"action": "store_true"}), ("--require-sidecars", {"action": "store_true"}), ("--skip-scene-files", {"action": "store_true"}))),
    ):
        p = sub.add_parser(name)
        for flag, kw in flags:
            p.add_argument(flag, **kw)

    args = parser.parse_args(argv)
    try:
        if args.cmd == "prepare":
            res = prepare_subset_root(_parse_codes_arg(args.codes), args.live_ships, args.candidate_dir, args.live_manifest, args.out_root, godot_exe=args.godot_exe, project_dir=args.project_dir, force=args.force, require_sidecars=args.require_sidecars)
        elif args.cmd == "run":
            res = run_gate9_build(_parse_codes_arg(args.codes), args.live_ships, args.candidate_dir, args.live_manifest, args.out_root, godot_exe=args.godot_exe, project_dir=args.project_dir, force=args.force, require_sidecars=args.require_sidecars, require_scene_files=not args.skip_scene_files, vdc2_target=args.vdc2, cold_cut=args.cold_cut, timeout=args.timeout)
        elif args.cmd == "scan-log":
            res = scan_godot_log(Path(args.log).read_text(encoding="utf-8", errors="replace"), args.exit_code, required_marker=args.required_marker)
        elif args.cmd == "verify-gen":
            res = verify_gen_manifest(args.gen_manifest, args.subset_manifest, _parse_codes_arg(args.codes), require_sidecars=args.require_sidecars, require_scene_files=not args.skip_scene_files)
        elif args.cmd == "verify-vdc2":
            res = _verify_vdc2_target(args.target, cold_cut=args.cold_cut, require_zstd_magic=args.require_zstd_magic)
        else:
            if not args.vdc2 and not args.skip_vdc2:
                raise ValueError("verify-all requires --vdc2 <path> (or pass --skip-vdc2 explicitly)")
            log_r = scan_godot_log(Path(args.log).read_text(encoding="utf-8", errors="replace"), args.exit_code, required_marker=args.required_marker)
            gen_r = verify_gen_manifest(args.gen_manifest, args.subset_manifest, _parse_codes_arg(args.codes), require_sidecars=args.require_sidecars, require_scene_files=not args.skip_scene_files)
            vdc_r = _verify_vdc2_target(args.vdc2, cold_cut=args.cold_cut) if args.vdc2 else None
            errs = [*log_r["errors"], *gen_r["errors"], *(vdc_r["errors"] if vdc_r else [])]
            res = {"ok": not errs, "log": log_r, "gen": gen_r, "vdc2": vdc_r, "errors": errs}
    except (OSError, ValueError, json.JSONDecodeError, subprocess.SubprocessError) as exc:
        print(json.dumps({"ok": False, "errors": [str(exc)]}, indent=2), file=sys.stderr)
        return 1
    print(json.dumps(res, indent=2), file=(sys.stdout if res.get("ok") else sys.stderr))
    return 0 if res.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
