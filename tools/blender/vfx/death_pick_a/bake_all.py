"""Unified Blender 4.5 CLI entrypoint for Issue 3562 Stage 1 (Pick A) per-faction death flipbooks.

Usage:
  blender.exe -b -t 8 --python-exit-code 1 -P tools/blender/vfx/death_pick_a/bake_all.py -- OUT
      [--phase sim|render|all] [--assets death_sunward_core,...] [--tile 512] [--samples 0]
      [--resolution 0] [--cpu]

Merges per-asset records into OUT/bake.json so staged GPU jobs can run each faction in its own
watchdog step without clobbering earlier steps.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import sys
import time

import bpy

HERE = pathlib.Path(__file__).resolve().parent
VFX_DIR = HERE.parent
for p in (str(HERE), str(VFX_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

import build_chorus
import build_damage_vent
import build_eclipse
import build_glasswright
import build_hullbreaker
import build_meridian
import build_sunward
import common
from specs import ASSETS, DEFAULT_TILE, resolve_assets


def _record_matches_live_spec(asset_key: str, rec: dict) -> bool:
    """Issue 4580 Neon R1: a record whose metadata contradicts current specs.py is stale.

    Happens when specs change mid-stage (e.g. Meridian loses its Mantaflow orb, Sunward drops
    wavelet noise_scale from 2 to 0) but a previous `bake.json` still holds the old record for
    an asset that was not re-baked in this call. The provenance gate in pack_and_sheets must
    only see records that match the LIVE spec.
    """
    if asset_key not in ASSETS:
        return False
    spec = ASSETS[asset_key]
    if spec["requires_mantaflow"]:
        if int(rec.get("resolution", 0)) != int(spec["mantaflow_res"]):
            return False
        if int(rec.get("noise_scale", -1)) != int(spec["noise_scale"]):
            return False
    else:
        # Non-Mantaflow assets write resolution=0 and noise_scale=0; anything else is stale.
        if int(rec.get("resolution", 0)) != 0:
            return False
        if int(rec.get("noise_scale", 0)) != 0:
            return False
    return True


def dispatch_asset(asset_key: str, out_dir: pathlib.Path, *, phase: str, tile: int, samples: int, resolution: int, cpu: bool):
    spec = ASSETS[asset_key]
    eff_samples = int(samples) if samples > 0 else (4 if cpu else spec["default_samples"])
    if asset_key == "death_sunward_core":
        return build_sunward.run(out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key == "death_hullbreaker_core":
        return build_hullbreaker.run(out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key == "death_eclipse_void":
        return build_eclipse.run(out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key == "death_glasswright_shatter":
        return build_glasswright.run(out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key in ("death_chorus_rupture", "death_chorus_ichor"):
        return build_chorus.run(asset_key, out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key == "death_meridian_arc_blast":
        return build_meridian.run(out_dir, phase=phase, tile=tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    if asset_key == "damage_vent":
        # Issue 4580 standalone 4K vent plume. tile defaults to 1024 per-cell (bake_all passes
        # the shared --tile; callers producing the 4K atlas pass --tile 1024).
        vent_tile = tile if tile > 0 else 1024
        return build_damage_vent.run(out_dir, phase=phase, tile=vent_tile, samples=eff_samples, resolution=resolution, cpu=cpu)
    raise ValueError(f"No builder registered for {asset_key}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out", type=pathlib.Path)
    p.add_argument("--phase", choices=("all", "sim", "render"), default="all")
    p.add_argument("--assets", default="")
    p.add_argument("--tile", type=int, default=DEFAULT_TILE)
    p.add_argument("--samples", type=int, default=0)
    p.add_argument("--resolution", type=int, default=0)
    p.add_argument("--cpu", action="store_true")
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
    args = p.parse_args(argv)

    out_dir = args.out.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    selected = resolve_assets(args.assets)

    manifest_path = out_dir / "bake.json"
    existing = {}
    if manifest_path.is_file():
        try:
            existing = json.loads(manifest_path.read_text(encoding="utf-8"))
        except Exception:
            existing = {}
    # Issue 4580 Neon R1: drop stale carry-over records that no longer match live specs.py so a
    # mid-stage spec change (ozone orb removal, noise_scale 2 -> 0) cannot leak old metadata
    # into the manifest when only a subset is re-baked in this call.
    stale_records = []
    records = {}
    for key, rec in dict(existing.get("records") or {}).items():
        if _record_matches_live_spec(key, rec):
            records[key] = rec
        else:
            stale_records.append(key)
    if stale_records:
        print(f"BAKE_MANIFEST_PRUNED_STALE assets={stale_records}", flush=True)

    t0 = time.monotonic()
    for asset_key in selected:
        rec = dispatch_asset(
            asset_key,
            out_dir,
            phase=args.phase,
            tile=args.tile,
            samples=args.samples,
            resolution=args.resolution,
            cpu=args.cpu,
        )
        if args.phase != "sim":
            records[asset_key] = rec

    if args.phase != "sim":
        backends = sorted({str(r.get("backend", "")) for r in records.values() if r.get("backend")})
        if args.cpu:
            overall_mode = "cpu-selftest"
            overall_status = "selftest_cpu"
        elif backends and all(b in ("OPTIX", "CUDA") for b in backends):
            overall_mode = f"{backends[0].lower()}-full"
            overall_status = "baked_gpu"
        else:
            overall_mode = "unknown"
            overall_status = "incomplete"

        manifest = dict(
            issue=3562,
            stage="stage1_pick_a",
            mode=overall_mode,
            status=overall_status,
            blender=bpy.app.version_string,
            palette_sha256=hashlib.sha256(common.LOOK_FILE.read_bytes()).hexdigest(),
            tile=args.tile,
            records=records,
            seconds_last_call=round(time.monotonic() - t0, 2),
        )
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")
        print(f"BAKE_MANIFEST_WRITTEN {manifest_path} assets={len(records)} mode={overall_mode}", flush=True)


if __name__ == "__main__":
    main()
