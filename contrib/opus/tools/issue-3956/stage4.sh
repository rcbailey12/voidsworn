#!/bin/sh
# Issue 3956: the Colab runner's stage 4 checks on one ship (tools/colab/colab_bake_runner.py ship_steps), for a Windows PC
# with a real Blender 4.5 (Git Bash): sheet_hull build, sheet_contract_selftest, audit, audit_selftest. CPU only.
# usage: stage4.sh SHIP OUT REPO     (OUT must not exist)
# $BLENDER: blender.exe; $PY: python. Stops with a nonzero exit at the first failed step.
set -eu
SHIP=$1; OUT=$2; REPO=$3
B=${BLENDER:?set BLENDER to blender.exe}; PY=${PY:-python}
[ -e "$OUT" ] && { echo "refusing to reuse $OUT: give a fresh output folder"; exit 2; }
export CUDA_VISIBLE_DEVICES=-1
cd "$REPO"
CELL=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
export R209_SHIP="$(cygpath -w "$REPO/tools/recipe/ships/$SHIP.json")" R209_HULL=sheet_hull
mkdir -p "$OUT/build"; W=$(cygpath -w "$OUT")
BL="$B -b --factory-startup --python-exit-code 1"
echo "== $SHIP stage 4 head $(git rev-parse HEAD)"
$BL -P tools/blender/r209/sheet_hull.py -- "$W\\build" "$CELL" > "$OUT/build.log" 2>&1 && echo "build exit 0" || { echo "build FAIL"; tail -20 "$OUT/build.log"; exit 1; }
grep -q "\[209\] {" "$OUT/build.log" || { echo "build FAIL: no [209] line"; exit 1; }
$BL -P tools/recipe/sheet_contract_selftest.py -- "$R209_SHIP" "$W\\build" > "$OUT/contract.log" 2>&1 && echo "contract exit 0" || { echo "contract FAIL"; tail -20 "$OUT/contract.log"; exit 1; }
$BL "$W\\build\\$CELL.blend" -P tools/recipe/audit.py -- "$W\\audit.json" > "$OUT/audit.log" 2>&1 && echo "audit exit 0" || { echo "audit FAIL"; tail -20 "$OUT/audit.log"; exit 1; }
$BL "$W\\build\\$CELL.blend" -P tools/recipe/audit_selftest.py -- "$W\\audit_selftest" > "$OUT/audit_selftest.log" 2>&1 && echo "audit_selftest exit 0" || { echo "audit_selftest FAIL"; tail -20 "$OUT/audit_selftest.log"; exit 1; }
tail -3 "$OUT/contract.log"; grep -E "^(PASS|FAIL|RESULT)|result" "$OUT/audit.log" | tail -3; tail -2 "$OUT/audit_selftest.log"
