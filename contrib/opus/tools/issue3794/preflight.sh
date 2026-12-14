#!/bin/sh
# Issue 3794 cloud baked pre-flight for one ship, the Colab runner's stage 5 and 7 checks:
# bake_sheet (RES, SAMPLES), detail_check, export7, check_export src=job, check_export_selftest.
# usage: preflight.sh SHIP RES OUT REPO [SAMPLES]     (OUT must not exist: every run bakes its own blend; SAMPLES default 4)
# Colab bakes at 4096 x64 on an OptiX GPU (tools/colab/colab_bake_runner.py step 5); this runs on CPU. Pass 64 to match the
# production samples. Issue 3864 (Meridian O3, Dec 2026): cloud x4 and x16 read the same (0.140), but Colab's OptiX bake
# read 0.118. Cause (run 3, proven on the PC's RTX 5080, same build): a face lying exactly on another (a closed panel box's
# underside on its beam) bakes black on the CPU (the coincident face is a hit at distance 0) and open on OptiX, and the detail
# check counts it as skin when the surface under it is thicker than its 0.03 L cover reach. A sheet with such faces reads
# higher here than on Colab; treat a cloud albedo margin under about 0.025 as unproven until a GPU bake confirms it.
# Needs a `blender` shim at $BLENDER (default /tmp/w/blender) that runs the pip bpy module on
# `-b [blend] -P script -- args` (blender_shim_run.py here), and $PY, a python with numpy and Pillow.
# Stops with a nonzero exit at the first failed step.
set -eu
SHIP=$1; RES=$2; OUT=$3; REPO=$4; SAMPLES=${5:-4}
B=${BLENDER:-/tmp/w/blender}; PY=${PY:-python3}
[ -e "$OUT" ] && { echo "refusing to reuse $OUT: give a fresh output folder"; exit 2; }
cd "$REPO"
SHA=$(git rev-parse HEAD); DIRTY=$(git status --porcelain -- tools | wc -l)
CELL=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
CODE=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['game_code'])")
export R209_SHIP="$REPO/tools/recipe/ships/$SHIP.json"
mkdir -p "$OUT"
echo "== $SHIP ($CODE) head $SHA (uncommitted tool files: $DIRTY) requested $RES x$SAMPLES"
$B -b -P tools/blender/r209/bake_sheet.py -- "$OUT" none none "$CELL" "$RES" "$SAMPLES" > "$OUT/bake.log" 2>&1 || { echo "bake FAIL"; exit 1; }
python3 -c "import json;d=json.load(open('$OUT/$CELL.json'));print('baked res', d['res'], 'parts', d['parts_res'], 'samples', d['samples'])"
$B -b "$OUT/$CELL.blend" -P tools/recipe/detail_check.py -- "$OUT" "$CELL" "$R209_SHIP" > "$OUT/detail.log" 2>&1 || true
grep -E "^(PASS detail check|detail check FAIL|OPT-OUT)" "$OUT/detail.log"
grep -q "^PASS detail check" "$OUT/detail.log" || { echo "detail FAIL"; exit 1; }
$B -b "$OUT/$CELL.blend" -P tools/recipe/export7.py -- "$R209_SHIP" "$OUT/export/$CODE" > "$OUT/export7.log" 2>&1 && echo "export7 exit 0" || { echo "export7 FAIL"; exit 1; }
$PY -B tools/recipe/check_export.py "$R209_SHIP" "$OUT/export/$CODE" "src=$OUT" > "$OUT/check_export.log" 2>&1 && echo "check_export exit 0" \
  || { grep -E "PROBLEM|FAIL" "$OUT/check_export.log"; echo "check_export FAIL (a 'maps under the floor' line alone is the proxy resolution)"; exit 1; }
$PY -B tools/recipe/check_export_selftest.py "$R209_SHIP" "$OUT/export/$CODE" "src=$OUT" > "$OUT/selftest.log" 2>&1 && echo "selftest exit 0" || { echo "selftest FAIL"; exit 1; }
grep -E "^PASS" "$OUT/check_export.log" "$OUT/selftest.log"
