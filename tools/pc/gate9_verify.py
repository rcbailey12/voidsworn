"""Fail-closed Gate #9 subset-manifest staging verifier, log scanner, and VDC2 checker."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import sys
from typing import Any, Iterable, Mapping

CODE_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_-]*$")
HEX64_RE = re.compile(r"^[0-9a-fA-F]{64}$")
ASSET_SUFFIXES = frozenset({".glb", ".png", ".jpg", ".jpeg", ".webp"})
SKIP_SUFFIXES = frozenset({".import", ".uid", ".tmp", ".bak"})
FACTION_TO_STEM = {
    "sunward": "voidsworn", "voidsworn": "voidsworn",
    "meridian": "hegemony", "hegemony": "hegemony",
    "hullbreakers": "corsair", "corsair": "corsair",
    "glasswrights": "ithar", "ithar": "ithar",
    "eclipse": "deathless", "deathless": "deathless",
    "chorus": "chorus",
}
SHIELDED_STEMS = frozenset({"voidsworn", "hegemony", "corsair", "ithar"})
UNSHIELDED_STEMS = frozenset({"chorus", "deathless"})
ALL_STEMS = SHIELDED_STEMS | UNSHIELDED_STEMS
GODOT_ERROR_TOKENS = (
    "SCRIPT ERROR:",
    "Parse Error:",
    "Compile Error:",
    "ERROR: Failed to load script",
    "Failed to load script",
    "[assets] ships incomplete:",
    "imports failed this run:",
)
VDC2_CHECKSUM_BYTES = 32
VDC2_MAGIC = b"VDC2"
VDC2_HEADER_BYTES = 16
VDC2_PAYLOAD_OFFSET = VDC2_CHECKSUM_BYTES + VDC2_HEADER_BYTES
VDC2_COMP_MODE_ZSTD = 2
VDC2_MAX_BYTES = 512 * 1024 * 1024
ZSTD_FRAME_MAGIC = b"\x28\xb5\x2f\xfd"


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


def _validate_codes(codes: Iterable[str]) -> list[str]:
    result: list[str] = []
    seen: set[str] = set()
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
    fac = str(spec.get("faction", "") or "").strip()
    cls = str(spec.get("cls", "") or "").strip()
    wing_role = str(spec.get("wing_role", "") or "").strip()
    env_map = env or {}
    bake_look_v4 = env_map.get("VS_BAKE_LOOK_V4", "1") != "0"
    bake_shields_v4 = env_map.get("VS_BAKE_SHIELDS_V4", "1") != "0"
    stem = faction_stem(fac)
    if not fac:
        return {"bake_look": False, "bake_shield": False, "fit_detail": False, "expect_lods": False, "stem": ""}
    if code.startswith("station_") or code in ("O1_37", "O3_11") or cls.lower() in ("station", "beacon"):
        return {"bake_look": False, "bake_shield": False, "fit_detail": False, "expect_lods": False, "stem": stem}
    if cls == "Squadron":
        return {"bake_look": bake_look_v4 and bool(wing_role), "bake_shield": False, "fit_detail": False, "expect_lods": True, "stem": stem}
    return {"bake_look": bake_look_v4, "bake_shield": bake_shields_v4 and (stem in SHIELDED_STEMS), "fit_detail": True, "expect_lods": bool(cls), "stem": stem}


def build_assets_command(
    godot_exe: str | Path, project_dir: str | Path, subset_ships_dir: str | Path, fresh_gen_dir: str | Path, *, force: bool = False
) -> list[str]:
    """Construct an isolated build_assets.gd command using --ships-only, never --only-codes on shared gen/."""
    proj, subset, gen = Path(project_dir).resolve(), Path(subset_ships_dir).resolve(), Path(fresh_gen_dir).resolve()
    if _is_within(gen, proj / "gen"):
        raise ValueError(f"staging --gen must not target live gen directory: {gen}")
    if _is_within(subset, proj / "assets" / "ships"):
        raise ValueError(f"staging --ships must not target live assets/ships directory: {subset}")
    cmd = [
        str(godot_exe), "--headless", "--path", str(project_dir), "--script", "res://render/build_assets.gd",
        "--", "--ships-only", "--ships", subset.as_posix(), "--gen", gen.as_posix(),
    ]
    if force:
        cmd.append("--force")
    return cmd


def assert_no_staged_scene_copy(staged_gen_dir: str | Path, live_gen_dir: str | Path) -> None:
    """Refuse copying staged .scn caches into live gen/; live installs must rebuild in live gen/."""
    raise ValueError(
        f"refusing to copy staged .scn from {Path(staged_gen_dir)} to {Path(live_gen_dir)}: "
        "staged scenes reference staging gen/ resources; rebuild in live gen/ with --ships-only instead"
    )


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


def verify_sidecars(
    ship_dir: str | Path,
    code: str,
    *,
    expected_files: Mapping[str, Any] | None = None,
    expected_sidecar_hashes: Mapping[str, Any] | None = None,
    expected_meta: Mapping[str, str] | None = None,
    require_sidecars: bool = False,
) -> dict[str, Any]:
    """Verify asset and sidecar JSON SHA-256 parity (manifest_entry.json, <CODE>_check.json, <CODE>_export.json)."""
    folder, errors, checked = Path(ship_dir), [], []
    ref_table = _normalize_file_table(expected_files, f"{code} manifest files", errors) if expected_files is not None else None
    if ref_table:
        _check_disk_hashes(folder, ref_table, f"{code} manifest files", errors)
    if expected_sidecar_hashes:
        _check_disk_hashes(folder, _normalize_file_table(expected_sidecar_hashes, f"{code} sidecar digests", errors), f"{code} sidecar digests", errors)

    ref_shas = {k: v[0] for k, v in ref_table.items()} if ref_table else None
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
            tbl = _normalize_file_table(doc.get("files"), f"{code}/{name}", errors)
            _check_disk_hashes(folder, tbl, f"{code}/{name}", errors)
            if ref_shas is not None and tbl and {k: v[0] for k, v in tbl.items()} != ref_shas:
                errors.append(f"{code}/{name}: files SHA-256 map disagrees with subset manifest")
            if expected_meta:
                if doc.get("faction") and faction_stem(doc["faction"]) != faction_stem(expected_meta.get("faction", "")):
                    errors.append(f"{code}/{name}: faction disagrees with subset manifest")
                if doc.get("cls") and str(doc["cls"]).strip() != expected_meta.get("cls", ""):
                    errors.append(f"{code}/{name}: cls disagrees with subset manifest")
        elif name == f"{code}_export.json":
            if "code" in doc and doc["code"] != code:
                errors.append(f"{code}/{name}: code mismatch ({doc['code']!r} != {code!r})")
            tbl = _normalize_file_table(doc.get("files"), f"{code}/{name}", errors)
            _check_disk_hashes(folder, tbl, f"{code}/{name}", errors)
            if ref_shas is not None and tbl and {k: v[0] for k, v in tbl.items()} != ref_shas:
                errors.append(f"{code}/{name}: files SHA-256 map disagrees with subset manifest")
            if isinstance(doc.get("manifest"), dict) and "files" in doc["manifest"]:
                mtbl = _normalize_file_table(doc["manifest"].get("files"), f"{code}/{name} manifest", errors)
                _check_disk_hashes(folder, mtbl, f"{code}/{name} manifest", errors)
                if ref_shas is not None and mtbl and {k: v[0] for k, v in mtbl.items()} != ref_shas:
                    errors.append(f"{code}/{name}: embedded manifest files disagree with subset manifest")
        elif name == f"{code}_check.json":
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
    return {"ok": not errors, "code": code, "checked_sidecars": checked, "errors": errors}


def _resolve_candidate_map(codes: list[str], candidate_dirs: Mapping[str, str | Path] | str | Path | None) -> dict[str, Path]:
    if candidate_dirs is None:
        return {}
    if isinstance(candidate_dirs, Mapping):
        return {str(k): Path(v) for k, v in candidate_dirs.items()}
    root = Path(candidate_dirs)
    return {code: root / code for code in codes if (root / code).is_dir()}


def _resolve_ship_meta(code: str, live_row: Mapping[str, Any], src_dir: Path) -> tuple[str, str, str]:
    entry: Mapping[str, Any] = {}
    if (src_dir / "manifest_entry.json").is_file():
        loaded = _read_json(src_dir / "manifest_entry.json")
        if not isinstance(loaded, dict):
            raise ValueError(f"{code}: manifest_entry.json must be a JSON object")
        entry = loaded
    live_fac, cand_fac = str(live_row.get("faction", "") or "").strip(), str(entry.get("faction", "") or "").strip()
    if live_fac and cand_fac and faction_stem(live_fac) != faction_stem(cand_fac):
        raise ValueError(f"{code}: faction mismatch between live manifest ({live_fac}) and candidate ({cand_fac})")
    fac = cand_fac or live_fac
    if not fac or faction_stem(fac) not in ALL_STEMS:
        raise ValueError(f"{code}: missing or unknown faction ({fac!r})")
    live_cls, cand_cls = str(live_row.get("cls", "") or "").strip(), str(entry.get("cls", "") or "").strip()
    if live_cls and cand_cls and live_cls != cand_cls:
        raise ValueError(f"{code}: cls mismatch between live manifest ({live_cls}) and candidate ({cand_cls})")
    cls = cand_cls or live_cls
    if not cls:
        raise ValueError(f"{code}: missing cls metadata (build_assets.gd would skip class LOD scaling)")
    return fac, cls, str(entry.get("wing_role") or live_row.get("wing_role") or "").strip()


def prepare_subset_root(
    codes: Iterable[str],
    live_ships_dir: str | Path | None,
    candidate_dirs: Mapping[str, str | Path] | str | Path | None,
    live_manifest_path: str | Path | None,
    out_root: str | Path,
    *,
    godot_exe: str | Path = "godot",
    project_dir: str | Path | None = None,
    require_sidecars: bool = False,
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

    inferred_project = Path(project_dir).resolve() if project_dir is not None else (
        live_ships.parent.parent if live_ships and live_ships.name == "ships" and live_ships.parent.name == "assets" else Path("godot")
    )
    cmd = build_assets_command(godot_exe, inferred_project, subset_ships, fresh_gen)

    planned: list[tuple[str, Path, str, str, str, dict[str, dict[str, Any]]]] = []
    for code in ship_codes:
        from_cand = code in cand_map
        src_dir = cand_map[code].resolve() if from_cand else (live_ships / code if live_ships else None)
        if src_dir is None or not src_dir.is_dir() or not (src_dir / f"{code}.glb").is_file():
            raise ValueError(f"{code}: missing source folder or {code}.glb")
        live_row = live_meta.get(code, {}) if isinstance(live_meta.get(code), dict) else {}
        fac, cls, wing_role = _resolve_ship_meta(code, live_row, src_dir)
        files = {
            p.name: {"bytes": p.stat().st_size, "sha256": sha256_file(p)}
            for p in sorted(src_dir.iterdir()) if p.is_file() and p.suffix.lower() in ASSET_SUFFIXES
        }
        if not from_cand and isinstance(live_row.get("files"), dict) and live_row["files"]:
            lerrs: list[str] = []
            _check_disk_hashes(src_dir, _normalize_file_table(live_row["files"], f"{code} live manifest", lerrs), f"{code} live manifest", lerrs)
            if lerrs:
                raise ValueError("; ".join(lerrs))
        sc = verify_sidecars(src_dir, code, expected_files=files, expected_meta={"faction": fac, "cls": cls}, require_sidecars=require_sidecars)
        if not sc["ok"]:
            raise ValueError("; ".join(sc["errors"]))
        planned.append((code, src_dir, fac, cls, wing_role, files))

    subset_ships.mkdir(parents=True, exist_ok=True)
    fresh_gen.mkdir(parents=True, exist_ok=True)
    subset_manifest_ships: dict[str, Any] = {}
    for code, src_dir, fac, cls, wing_role, files in planned:
        dest_dir = subset_ships / code
        dest_dir.mkdir(parents=True, exist_ok=True)
        sidecars: dict[str, dict[str, Any]] = {}
        sidecar_names = {"manifest_entry.json", f"{code}_check.json", f"{code}_export.json"}
        for p in sorted(src_dir.iterdir()):
            if not p.is_file() or p.suffix.lower() in SKIP_SUFFIXES:
                continue
            dst = dest_dir / p.name
            shutil.copy2(p, dst)
            copied_sha = sha256_file(dst)
            if p.name in files and copied_sha != files[p.name]["sha256"]:
                raise ValueError(f"{code}: copy verification failed for {p.name}")
            if p.name in sidecar_names:
                sidecars[p.name] = {"bytes": dst.stat().st_size, "sha256": copied_sha}
        row: dict[str, Any] = {"faction": fac, "cls": cls, "files": files}
        if wing_role:
            row["wing_role"] = wing_role
        if sidecars:
            row["sidecars"] = sidecars
        subset_manifest_ships[code] = row

    subset_manifest_path = subset_ships / "manifest.json"
    _write_json(subset_manifest_path, {"note": "Isolated Gate #9 subset manifest generated by tools/pc/gate9_verify.py", "ships": subset_manifest_ships})
    return {"ok": True, "codes": ship_codes, "subset_ships_dir": str(subset_ships), "subset_manifest_path": str(subset_manifest_path), "fresh_gen_dir": str(fresh_gen), "command": cmd}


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


def verify_gen_manifest(
    gen_manifest_path: str | Path,
    subset_manifest_path: str | Path,
    requested_codes: Iterable[str],
    *,
    env: Mapping[str, str] | None = None,
    require_sidecars: bool = False,
    require_scene_files: bool = False,
) -> dict[str, Any]:
    """Verify exact code coverage, look_bake, non-skipped shields, LOD metadata, and sidecar SHA-256 parity."""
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

    errors: list[str] = []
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

    subset_root, gen_root, per_ship = sub_path.parent, gen_path.parent, {}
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
            errors.extend(verify_sidecars(
                subset_root / code, code, expected_files=files_map, expected_sidecar_hashes=srow.get("sidecars"),
                expected_meta={"faction": fac, "cls": cls}, require_sidecars=require_sidecars,
            )["errors"])

        flags = expected_bake_flags(code, srow, env=env)
        if not _pos_int(grow.get("v")):
            errors.append(f"{code}: gen row version v={grow.get('v')!r} indicates failed or stale import")
        res_path = str(grow.get("res", "") or "").replace("\\", "/").strip()
        if not res_path or not res_path.endswith(f"ships/{code}.scn"):
            errors.append(f"{code}: gen row res path invalid ({res_path!r})")
        if flags["expect_lods"] and not _pos_int(grow.get("lod_v")):
            errors.append(f"{code}: gen row missing lod_v >= 1")
        look_sig = grow.get("look_bake")
        if flags["bake_look"] and (not isinstance(look_sig, str) or not look_sig.strip()):
            errors.append(f"{code}: missing look_bake in gen manifest (faction={fac}, cls={cls})")
        if grow.get("shield_skipped"):
            errors.append(f"{code}: gen manifest reports shield_skipped=true (runtime fallback)")
        if flags["bake_shield"] and (not isinstance(grow.get("shield"), str) or not str(grow["shield"]).strip()):
            errors.append(f"{code}: shielded ship missing shield cage path in gen manifest")
        if require_scene_files:
            if not (gen_root / "ships" / f"{code}.scn").is_file():
                errors.append(f"{code}: missing staged scene file ships/{code}.scn")
            if flags["bake_shield"] and not (gen_root / "shields" / f"{code}.res").is_file():
                errors.append(f"{code}: missing staged shield file shields/{code}.res")
        per_ship[code] = {
            "faction": fac, "cls": cls, "expect_look": flags["bake_look"], "expect_shield": flags["bake_shield"],
            "has_look_bake": isinstance(look_sig, str) and bool(look_sig.strip()),
            "has_shield": isinstance(grow.get("shield"), str) and bool(grow["shield"].strip()),
            "shield_skipped": bool(grow.get("shield_skipped")),
        }
    return {"ok": not errors, "requested_codes": sorted(req_set), "gen_codes": sorted(gen_ships), "ships": per_ship, "errors": errors}


def cold_cut_env(base_env: Mapping[str, str] | None = None) -> dict[str, str]:
    """Return an environment mapping with VS_DEATH_CUT_DISK=0 for cold-cut proof runs."""
    out = dict(os.environ if base_env is None else base_env)
    out["VS_DEATH_CUT_DISK"] = "0"
    return out


def verify_vdc2_file(
    path: str | Path, *, key: str | None = None, expected_mode: int = VDC2_COMP_MODE_ZSTD,
    max_bytes: int = VDC2_MAX_BYTES, require_zstd_magic: bool = False,
) -> dict[str, Any]:
    """Verify a death-cut cache .bin entry matching godot/fx/fx_death_cut_cache.gd on-disk layout."""
    file_path = Path(path)
    resolved_key = file_path.stem if key is None else str(key)
    if not file_path.is_file():
        return {"ok": False, "path": str(file_path), "errors": [f"VDC2 file not found: {file_path}"]}
    data, errors = file_path.read_bytes(), []
    if len(data) >= 4 and data[:4] == VDC2_MAGIC and (len(data) < 36 or data[32:36] != VDC2_MAGIC):
        errors.append("VDC2 magic found at offset 0 instead of offset 32 (missing 32-byte keyed SHA-256 checksum)")
    if len(data) <= VDC2_PAYLOAD_OFFSET:
        errors.append(f"VDC2 file too small ({len(data)} bytes; need > {VDC2_PAYLOAD_OFFSET} for checksum+header+payload)")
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
    folder = Path(cache_dir)
    env_map = os.environ if env is None else env
    is_cold = (env_map.get("VS_DEATH_CUT_DISK") == "0") if cold_cut is None else bool(cold_cut)
    bins = sorted(folder.glob("*.bin")) if folder.is_dir() else []
    errors: list[str] = []
    if is_cold:
        if bins:
            errors.append(f"VS_DEATH_CUT_DISK=0 cold-cut proof expected 0 .bin entries, found {len(bins)}")
        return {"ok": not errors, "mode": "cold_cut", "vs_death_cut_disk": "0", "cache_dir": str(folder), "entries": [], "errors": errors}
    if not folder.is_dir():
        return {"ok": False, "mode": "warm_cache", "vs_death_cut_disk": "1", "cache_dir": str(folder), "entries": [], "errors": [f"VDC2 cache directory not found: {folder}"]}
    if len(bins) < min_entries:
        errors.append(f"expected at least {min_entries} VDC2 .bin entry, found {len(bins)}")
    entries = [verify_vdc2_file(p, require_zstd_magic=require_zstd_magic) for p in bins]
    for entry in entries:
        if not entry["ok"]:
            errors.extend(f"{Path(entry['path']).name}: {err}" for err in entry["errors"])
    return {"ok": not errors, "mode": "warm_cache", "vs_death_cut_disk": "1", "cache_dir": str(folder), "entries": entries, "errors": errors}


def _parse_codes_arg(raw: str) -> list[str]:
    return [part.strip() for part in raw.split(",") if part.strip()]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Gate #9 subset-manifest staging verifier and VDC2 checker")
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_prep = sub.add_parser("prepare")
    for flag, kw in (
        ("--codes", {"required": True}),
        ("--live-ships", {}),
        ("--candidate-dir", {}),
        ("--live-manifest", {}),
        ("--out-root", {"required": True}),
        ("--godot-exe", {"default": "godot"}),
        ("--project-dir", {}),
        ("--require-sidecars", {"action": "store_true"}),
    ):
        p_prep.add_argument(flag, **kw)
    p_log = sub.add_parser("scan-log")
    p_log.add_argument("--log", required=True)
    p_log.add_argument("--exit-code", type=int, required=True)
    p_log.add_argument("--required-marker", default=None)
    p_gen = sub.add_parser("verify-gen")
    p_gen.add_argument("--gen-manifest", required=True)
    p_gen.add_argument("--subset-manifest", required=True)
    p_gen.add_argument("--codes", required=True)
    p_gen.add_argument("--require-sidecars", action="store_true")
    p_gen.add_argument("--require-scene-files", action="store_true")
    p_vdc = sub.add_parser("verify-vdc2")
    p_vdc.add_argument("target")
    p_vdc.add_argument("--cold-cut", action="store_true")
    p_vdc.add_argument("--require-zstd-magic", action="store_true")
    p_all = sub.add_parser("verify-all")
    p_all.add_argument("--log", required=True)
    p_all.add_argument("--exit-code", type=int, required=True)
    p_all.add_argument("--required-marker", default=None)
    p_all.add_argument("--gen-manifest", required=True)
    p_all.add_argument("--subset-manifest", required=True)
    p_all.add_argument("--codes", required=True)
    p_all.add_argument("--vdc2", default=None)
    p_all.add_argument("--cold-cut", action="store_true")
    p_all.add_argument("--require-sidecars", action="store_true")
    p_all.add_argument("--require-scene-files", action="store_true")

    args = parser.parse_args(argv)
    try:
        if args.cmd == "prepare":
            res = prepare_subset_root(
                _parse_codes_arg(args.codes), args.live_ships, args.candidate_dir, args.live_manifest,
                args.out_root, godot_exe=args.godot_exe, project_dir=args.project_dir, require_sidecars=args.require_sidecars,
            )
        elif args.cmd == "scan-log":
            res = scan_godot_log(Path(args.log).read_text(encoding="utf-8", errors="replace"), args.exit_code, required_marker=args.required_marker)
        elif args.cmd == "verify-gen":
            res = verify_gen_manifest(
                args.gen_manifest, args.subset_manifest, _parse_codes_arg(args.codes),
                require_sidecars=args.require_sidecars, require_scene_files=args.require_scene_files,
            )
        elif args.cmd == "verify-vdc2":
            target = Path(args.target)
            if args.cold_cut or target.is_dir():
                res = verify_vdc2_dir(target, cold_cut=True if args.cold_cut else None, require_zstd_magic=args.require_zstd_magic)
            else:
                res = verify_vdc2_file(target, require_zstd_magic=args.require_zstd_magic)
        else:
            log_r = scan_godot_log(Path(args.log).read_text(encoding="utf-8", errors="replace"), args.exit_code, required_marker=args.required_marker)
            gen_r = verify_gen_manifest(
                args.gen_manifest, args.subset_manifest, _parse_codes_arg(args.codes),
                require_sidecars=args.require_sidecars, require_scene_files=args.require_scene_files,
            )
            vdc_r = None
            if args.vdc2:
                vt = Path(args.vdc2)
                vdc_r = verify_vdc2_dir(vt, cold_cut=True if args.cold_cut else None) if (args.cold_cut or vt.is_dir()) else verify_vdc2_file(vt)
            errs = [*log_r["errors"], *gen_r["errors"], *(vdc_r["errors"] if vdc_r else [])]
            res = {"ok": not errs, "log": log_r, "gen": gen_r, "vdc2": vdc_r, "errors": errs}
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(json.dumps({"ok": False, "errors": [str(exc)]}, indent=2), file=sys.stderr)
        return 1
    print(json.dumps(res, indent=2), file=(sys.stdout if res.get("ok") else sys.stderr))
    return 0 if res.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
