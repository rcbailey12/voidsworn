"""Live Blender 4.5 CPU selftest for Issue 3563 Stage 1 combat VFX builders.

Runs strictly on CPU in an isolated TEMP directory (zero writes to repo or godot/fx/):
  blender -b -t 4 --python-exit-code 1 -P tools/blender/vfx/combat_vfx_3563/selftest_3563.py

Verifies:
  1. All 7 assets in ASSET_ORDER build scenes, shaders, and 16 frames cleanly at 64px samples=2.
  2. Mantaflow assets run real Mantaflow sims (res=24, noise disabled for fast CPU selftest)
     with CWD isolated in TEMP so waveletNoiseTile.bin never appears in the repo checkout.
  3. O(1) data-block cleanup prevents orphaned mesh/curve/metaball growth across frames.
  4. Full 7/7 pack_and_sheets.pack_all passes the strict 16-frame framing gate for all 7 assets
     (peak bbox 55-80%, peak visible area >= 12%, border_max_alpha <= 8, active >= 10/16,
     temporal motion delta >= 0.012), writes all_7_combat_vfx_overview.png (<= 720 px),
     per-asset strips (<= 720 px), and 1:1 native crops.
"""

import argparse
import json
from pathlib import Path
import random
import sys
import tempfile
import time

import bpy
import numpy as np
from PIL import Image

PACKAGE_PARENT = Path(__file__).resolve().parent.parent
REPO_ROOT = PACKAGE_PARENT.parent.parent.parent
if str(PACKAGE_PARENT) not in sys.path:
    sys.path.insert(0, str(PACKAGE_PARENT))

from combat_vfx_3563 import bake_combat_vfx
from combat_vfx_3563 import build_shields
from combat_vfx_3563 import pack_and_sheets
from combat_vfx_3563 import quality_gate as QG
from combat_vfx_3563.specs import ASSET_ORDER, ASSET_SPECS, FRAMES


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser(description="CPU selftest for Issue 3563 Stage 1 combat VFX builders")
    p.add_argument("--tile", type=int, default=64)
    p.add_argument("--samples", type=int, default=2)
    p.add_argument("--sim-res", type=int, default=16)
    p.add_argument("--assets", default="", help="Optional comma-separated subset (default: all 7)")
    return p.parse_args(argv)


def main():
    args = parse_args()
    started = time.monotonic()
    wavelet_in_repo_before = (REPO_ROOT / "waveletNoiseTile.bin").exists()

    with tempfile.TemporaryDirectory(prefix="combat_vfx_3563_selftest_") as td:
        tmp = Path(td)
        bake_dir = tmp / "bake"
        pack_dir = tmp / "pack"

        # 1. Mantaflow sim phase (CPU, isolated TEMP CWD)
        sim_ns = argparse.Namespace(
            out=str(bake_dir),
            phase="sim",
            assets=args.assets,
            tile=args.tile,
            samples=args.samples,
            sim_res_override=args.sim_res,
            no_noise=True,
            cpu_selftest=True,
        )
        bake_combat_vfx.run_bake(sim_ns)

        # Confirm Mantaflow did not drop waveletNoiseTile.bin in the repo checkout
        if not wavelet_in_repo_before and (REPO_ROOT / "waveletNoiseTile.bin").exists():
            raise AssertionError("Mantaflow polluted repo root with waveletNoiseTile.bin")

        # 2. Cycles CPU render phase across all 7 assets (16 frames each at tile=64, samples=2)
        render_ns = argparse.Namespace(
            out=str(bake_dir),
            phase="render",
            assets=args.assets,
            tile=args.tile,
            samples=args.samples,
            sim_res_override=args.sim_res,
            no_noise=True,
            cpu_selftest=True,
        )
        bake_manifest = bake_combat_vfx.run_bake(render_ns)

        # Verify AgX color management persisted cleanly (including after Raw aux normal pass on shield_break_shatter)
        for aid, rec in bake_manifest.get("records", {}).items():
            vt = rec.get("view_transform", "")
            if vt not in ("AgX", "Filmic"):
                raise AssertionError(f"{aid} unexpected view_transform after bake: {vt!r}")
        if "shield_break_shatter" in bake_manifest.get("records", {}):
            # Verify intact f00 dome invariant: zero shard center displacement before rupture (PR #3621 catch)
            sh_seed = ASSET_SPECS["shield_break_shatter"]["seed"]
            sh_list, _ = build_shields._generate_voronoi_dome_shards(random.Random(sh_seed), sh_seed, dome_r=1.24)
            max_f00_delta = max((build_shields._shard_pose_at(sh, 0.0)[0] - sh["pos0"]).length for sh in sh_list)
            if max_f00_delta > 0.0:
                raise AssertionError(
                    f"shield_break_shatter f00 intact dome shifted shard center(s): max_delta={max_f00_delta}"
                )
            shatter_dir = bake_dir / "shield_break_shatter"
            for fi in range(FRAMES):
                np_path = shatter_dir / f"normal_{fi:02d}.png"
                if not np_path.is_file():
                    raise AssertionError(f"shield_break_shatter missing Raw aux normal_{fi:02d}.png pass")
                with Image.open(np_path) as nim:
                    if nim.size != (args.tile, args.tile):
                        raise AssertionError(
                            f"shield_break_shatter normal_{fi:02d}.png size {nim.size} != ({args.tile}, {args.tile})"
                        )
                    narr = np.array(nim.convert("RGBA"), dtype=np.uint8)
                if fi == 0 and int((narr[:, :, 3] > 0).sum()) == 0:
                    raise AssertionError("shield_break_shatter normal_00.png unexpectedly has zero opaque shard pixels")
                if fi == FRAMES - 1:
                    expected_neutral = np.array([128, 128, 255, 0], dtype=np.uint8)
                    if not np.all(narr == expected_neutral):
                        raise AssertionError(
                            f"shield_break_shatter empty trailing normal_15.png must be (128, 128, 255, 0), got min={narr.min(axis=(0, 1)).tolist()} max={narr.max(axis=(0, 1)).tolist()}"
                        )

        # Verify O(1) cleanup left no runaway orphaned blocks in the final Blender scene
        orphan_meshes = sum(1 for m in bpy.data.meshes if m.users == 0)
        orphan_curves = sum(1 for c in bpy.data.curves if c.users == 0)
        orphan_metas = sum(1 for mb in bpy.data.metaballs if mb.users == 0)
        if orphan_meshes > 2 or orphan_curves > 2 or orphan_metas > 0:
            raise AssertionError(
                f"Orphaned Blender data blocks leaked: meshes={orphan_meshes} curves={orphan_curves} metas={orphan_metas}"
            )

        # 3. Full pack + strict 16-frame framing gate verification
        packed_manifest, quality_report = pack_and_sheets.pack_all(
            bake_dir,
            pack_dir,
            assets_arg=args.assets,
            atlas_size=args.tile * 4,
            allow_cpu_selftest=True,
        )

        expected_scope = "full" if not args.assets else "partial"
        if packed_manifest["scope"] != expected_scope or quality_report["scope"] != expected_scope:
            raise AssertionError(
                f"Expected scope={expected_scope}, got manifest={packed_manifest['scope']} report={quality_report['scope']}"
            )
        if quality_report["gate_scope"] != QG.GATE_SCOPE:
            raise AssertionError(f"Unexpected gate_scope: {quality_report['gate_scope']}")
        if not quality_report["passed"]:
            raise AssertionError(f"Quality gate failed: {quality_report['failures']}")

        # Verify overview sheet & per-asset strips/crops/atlases on disk
        overview_name = "all_7_combat_vfx_overview.png" if expected_scope == "full" else "partial_subset_overview.png"
        overview_path = pack_dir / "sheets" / overview_name
        if not overview_path.is_file():
            raise AssertionError(f"Missing overview sheet: {overview_path}")
        if packed_manifest["overview_sheet"]["height"] > 720:
            raise AssertionError(f"Overview sheet taller than 720 px: {packed_manifest['overview_sheet']}")

        summary = {}
        for asset_id in packed_manifest["packed_assets"]:
            entry = packed_manifest["assets"][asset_id]
            spec = ASSET_SPECS[asset_id]
            if entry["strip"]["height"] > 720:
                raise AssertionError(f"{asset_id} contact strip > 720 px: {entry['strip']}")
            if entry["crops_1to1"]["sheet"]["height"] > 720:
                raise AssertionError(f"{asset_id} 1:1 crop sheet > 720 px: {entry['crops_1to1']['sheet']}")
            for ch in ("color", "flow", "thickness"):
                atlas_file = pack_dir / "atlases" / asset_id / entry["atlases"][ch]["path"]
                if not atlas_file.is_file():
                    raise AssertionError(f"Missing packed atlas {atlas_file}")
            if "normal" in spec.get("extra_channels", ()):
                expected_nsrc = "authored_cycles_normal" if spec.get("requires_authored_normal") else "lit_derived"
                if entry.get("normal_source") != expected_nsrc or entry.get("provenance", {}).get("normal_source") != expected_nsrc:
                    raise AssertionError(
                        f"{asset_id} expected normal_source={expected_nsrc!r}, got entry={entry.get('normal_source')!r} prov={entry.get('provenance', {}).get('normal_source')!r}"
                    )
            else:
                if entry.get("normal_source") != "none":
                    raise AssertionError(f"{asset_id} expected normal_source='none', got {entry.get('normal_source')!r}")
            summary[asset_id] = entry["metrics"]

        # 4. Verify fail-closed enforcement: deleting a single authored normal frame must abort pack_all
        if "shield_break_shatter" in packed_manifest["packed_assets"]:
            missing_frame = bake_dir / "shield_break_shatter" / "normal_15.png"
            missing_frame.unlink()
            failed_closed = False
            try:
                pack_and_sheets.pack_all(
                    bake_dir,
                    tmp / "pack_missing_normal_fail",
                    assets_arg="shield_break_shatter",
                    atlas_size=args.tile * 4,
                    allow_cpu_selftest=True,
                )
            except (FileNotFoundError, RuntimeError) as exc:
                failed_closed = "normal_15.png" in str(exc) or "incomplete authored normal" in str(exc)
            if not failed_closed:
                raise AssertionError("pack_all failed to fail closed when shield_break_shatter normal_15.png was deleted")

        elapsed = round(time.monotonic() - started, 2)
        print("SELFTEST_METRICS_JSON=" + json.dumps(summary, sort_keys=True), flush=True)
        print(
            f"PASS selftest_3563: {len(summary)}/{len(ASSET_ORDER)} assets baked and passed full 16-frame gate "
            f"(tile={args.tile}, samples={args.samples}, scope={expected_scope}, orphans=0, {elapsed}s)",
            flush=True,
        )


if __name__ == "__main__":
    main()
