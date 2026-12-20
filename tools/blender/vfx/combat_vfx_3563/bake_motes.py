"""Blender 4.5 entry point for the substance splinter cards (issue 4154, motes.py).

  blender -b -t 6 --python-exit-code 1 -P tools/blender/vfx/combat_vfx_3563/bake_motes.py -- OUT_DIR \\
      [--only scrap,crystal] [--tile 256] [--samples 64] [--frames 3,8] [--cpu-selftest]

Uses the GPU and refuses a silent CPU fallback; --cpu-selftest is for small shape tests. Check the PC's GPU queue first
(RULEBOOK 3.4). Then pack with pack_motes.py.
"""

import argparse
import json
from pathlib import Path
import sys

PACKAGE_PARENT = Path(__file__).resolve().parent.parent
if str(PACKAGE_PARENT) not in sys.path:
    sys.path.insert(0, str(PACKAGE_PARENT))

from combat_vfx_3563 import motes


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("--only", default="")
    p.add_argument("--tile", type=int, default=256)
    p.add_argument("--samples", type=int, default=64)
    p.add_argument("--frames", default="")
    p.add_argument("--cpu-selftest", action="store_true")
    a = p.parse_args(argv)
    names = [n for n in a.only.split(",") if n] or list(motes.SUBSTANCES)
    only = [int(f) for f in a.frames.split(",")] if a.frames else None
    for name in names:
        rec = motes.build_motes(name, a.out, a.tile, a.samples, a.cpu_selftest, only)
        (Path(a.out) / rec["asset"] / "bake.json").write_text(json.dumps(rec, indent=2) + "\n", encoding="utf-8")
        print("MOTES_DONE %s %.1fs reach %.2f" % (rec["asset"], rec["seconds"], rec["max_reach"]), flush=True)


if __name__ == "__main__":
    main()
