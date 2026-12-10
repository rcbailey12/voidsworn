"""Blender 4.5 CLI entrypoint for Issue 3563 Stage 1 combat VFX flipbooks.

Usage:
  blender -b -t 6 --python-exit-code 1 -P tools/blender/vfx/combat_vfx_3563/bake_combat_vfx.py -- \\
      OUT_DIR [--phase all|sim|render] [--assets a,b] [--tile 512] [--samples 32] \\
      [--sim-res-override 0] [--no-noise] [--cpu-selftest]

Stages:
  --phase sim     Runs CPU Mantaflow simulations only (wpn_trail_exhaust_plume res=128 + noise 2,
                  heavy_hit_breach_plume res=160 + noise 2), writing verified gas_cache receipts.
  --phase render  Renders requested assets on OPTIX/CUDA Cycles GPU (refuses silent CPU fallback).
  --phase all     Runs sim (for Mantaflow assets) and render in one invocation.
"""

import argparse
import json
from pathlib import Path
import sys
import time

import bpy

PACKAGE_PARENT = Path(__file__).resolve().parent.parent
if str(PACKAGE_PARENT) not in sys.path:
    sys.path.insert(0, str(PACKAGE_PARENT))

from combat_vfx_3563.build_heavy_hit import build_heavy_hit_breach
from combat_vfx_3563.build_impacts import build_energy_impact, build_kinetic_impact
from combat_vfx_3563.build_muzzle_trail import build_exhaust_plume, build_muzzle_flash
from combat_vfx_3563.build_shields import build_shield_break_shatter, build_shield_impact_ripple
from combat_vfx_3563.specs import ASSET_ORDER, DEFAULT_SAMPLES, DEFAULT_TILE, MANTAFLOW_ASSETS, parse_asset_filter


def parse_args(argv=None):
    if argv is None:
        argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    p = argparse.ArgumentParser(description="Bake Issue 3563 Stage 1 combat VFX flipbooks in Blender 4.5")
    p.add_argument("out", help="Output bake directory")
    p.add_argument("--phase", choices=("all", "sim", "render"), default="all")
    p.add_argument("--assets", default="", help="Optional comma-separated subset of ASSET_ORDER")
    p.add_argument("--tile", type=int, default=DEFAULT_TILE)
    p.add_argument("--samples", type=int, default=DEFAULT_SAMPLES)
    p.add_argument("--sim-res-override", type=int, default=0, help="Override Mantaflow grid resolution (selftest only)")
    p.add_argument("--no-noise", action="store_true", help="Disable Mantaflow noise upres (selftest only)")
    p.add_argument(
        "--cpu-selftest",
        action="store_true",
        help="Explicit opt-in for CPU Cycles sanity renders in isolated TEMP unit tests",
    )
    return p.parse_args(argv)


def bake_asset(asset_id, out_dir, args):
    if asset_id == "wpn_impact_kinetic_core":
        if args.phase == "sim":
            return None
        return build_kinetic_impact(out_dir, tile=args.tile, samples=args.samples, allow_cpu_selftest=args.cpu_selftest)
    if asset_id == "wpn_impact_energy_core":
        if args.phase == "sim":
            return None
        return build_energy_impact(out_dir, tile=args.tile, samples=args.samples, allow_cpu_selftest=args.cpu_selftest)
    if asset_id == "wpn_muzzle_flash_heavy":
        if args.phase == "sim":
            return None
        return build_muzzle_flash(out_dir, tile=args.tile, samples=args.samples, allow_cpu_selftest=args.cpu_selftest)
    if asset_id == "wpn_trail_exhaust_plume":
        return build_exhaust_plume(
            out_dir,
            phase=args.phase,
            tile=args.tile,
            samples=args.samples,
            allow_cpu_selftest=args.cpu_selftest,
            sim_res_override=args.sim_res_override,
            disable_noise=args.no_noise,
        )
    if asset_id == "heavy_hit_breach_plume":
        return build_heavy_hit_breach(
            out_dir,
            phase=args.phase,
            tile=args.tile,
            samples=args.samples,
            allow_cpu_selftest=args.cpu_selftest,
            sim_res_override=args.sim_res_override,
            disable_noise=args.no_noise,
        )
    if asset_id == "shield_impact_ripple":
        if args.phase == "sim":
            return None
        return build_shield_impact_ripple(out_dir, tile=args.tile, samples=args.samples, allow_cpu_selftest=args.cpu_selftest)
    if asset_id == "shield_break_shatter":
        if args.phase == "sim":
            return None
        return build_shield_break_shatter(out_dir, tile=args.tile, samples=args.samples, allow_cpu_selftest=args.cpu_selftest)
    raise ValueError(f"Unsupported asset_id: {asset_id}")


def run_bake(args):
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    selected, is_filtered = parse_asset_filter(args.assets)

    started = time.monotonic()
    if args.phase == "sim":
        sim_records = {}
        for asset_id in selected:
            if asset_id not in MANTAFLOW_ASSETS:
                continue
            print(f"SIM_START {asset_id}", flush=True)
            rec = bake_asset(asset_id, out_dir, args)
            if rec is not None:
                sim_records[asset_id] = rec
                print(f"SIM_DONE {asset_id} {rec['sim_seconds']}s", flush=True)
        receipt = {
            "issue": 3563,
            "stage": "stage1_raw_signoff",
            "phase": "sim",
            "blender": bpy.app.version_string,
            "requested_assets": selected,
            "sim_records": sim_records,
            "seconds": round(time.monotonic() - started, 2),
        }
        (out_dir / "sim_receipt.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        print(f"SIM_ALL_DONE count={len(sim_records)}", flush=True)
        return receipt

    bake_path = out_dir / "bake.json"
    existing_records = {}
    if bake_path.exists():
        try:
            prev = json.loads(bake_path.read_text(encoding="utf-8"))
            if isinstance(prev.get("records"), dict):
                existing_records = dict(prev["records"])
        except Exception:
            existing_records = {}

    for asset_id in selected:
        print(f"BAKE_START {asset_id} tile={args.tile} samples={args.samples}", flush=True)
        rec = bake_asset(asset_id, out_dir, args)
        existing_records[asset_id] = rec
        print(f"BAKE_DONE {asset_id} backend={rec['render_backend']} seconds={rec['seconds']}", flush=True)

    ordered_records = {k: existing_records[k] for k in ASSET_ORDER if k in existing_records}
    first_rec = next(iter(ordered_records.values())) if ordered_records else {}
    manifest = {
        "issue": 3563,
        "stage": "stage1_raw_signoff",
        "blender": bpy.app.version_string,
        "asset_order": list(ASSET_ORDER),
        "requested_assets": selected,
        "filtered": bool(is_filtered),
        "mode": first_rec.get("mode", "cpu-selftest" if args.cpu_selftest else "unknown"),
        "render_backend": first_rec.get("render_backend", ""),
        "render_devices": first_rec.get("render_devices", []),
        "records": ordered_records,
        "seconds": round(time.monotonic() - started, 2),
    }
    bake_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"BAKE_MANIFEST_WRITTEN {bake_path} count={len(ordered_records)}", flush=True)
    return manifest


def main():
    args = parse_args()
    run_bake(args)


if __name__ == "__main__":
    main()
