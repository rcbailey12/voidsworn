#!/bin/sh
# Issue 3954: the Colab runner's stage 4, 5 and 7 checks on one Hullbreaker sheet ship, on a Windows PC with a real Blender 4.5
# (Git Bash). Copied from contrib/opus/tools/issue-3950/preflight.sh: sheet_hull build, sheet_contract_selftest, audit,
# audit_selftest; then bake_sheet (RES, 4 samples), detail_check, export7, check_export src=job, check_export_selftest.
# GPU (Board, Dec 14 2026): bake_sheet picks OptiX on the RTX 5080 through tools/blender/r209/cycles_devices.py.
# Run one preflight at a time: never two 4096 bakes on the 16 GB card at once.
# usage: preflight.sh SHIP RES OUT REPO     (OUT must not exist: every run builds and bakes its own blend)
# $BLENDER: blender.exe; $PY: a python with numpy and Pillow. Stops with a nonzero exit at the first failed step.
set -eu
SHIP=$1; RES=$2; OUT=$3; REPO=$4
B=${BLENDER:?set BLENDER to blender.exe}; PY=${PY:-python}
[ -e "$OUT" ] && { echo "refusing to reuse $OUT: give a fresh output folder"; exit 2; }
cd "$REPO"
SHA=$(git rev-parse HEAD); DIRTY=$(git status --porcelain -- tools | wc -l)
CELL=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
CODE=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['game_code'])")
export R209_SHIP="$(cygpath -w "$REPO/tools/recipe/ships/$SHIP.json")"
mkdir -p "$OUT/build"; W=$(cygpath -w "$OUT")
echo "== $SHIP ($CODE) head $SHA (uncommitted tool files: $DIRTY) requested $RES"
# stage 4
"$B" -b --factory-startup -P tools/blender/r209/sheet_hull.py -- "$W\\build" "$CELL" > "$OUT/build.log" 2>&1 || { echo "build FAIL"; tail -20 "$OUT/build.log"; exit 1; }
grep -q "\[209\] {" "$OUT/build.log" || { echo "build wrote no [209] line"; exit 1; }
echo "build exit 0"
"$B" -b --factory-startup -P tools/recipe/sheet_contract_selftest.py -- "$R209_SHIP" "$W\\build" > "$OUT/contract.log" 2>&1 \
  && echo "sheet_contract exit 0" || { grep -E "^(BAD|FAIL)" "$OUT/contract.log"; echo "sheet_contract FAIL"; exit 1; }
grep -E "skin modifiers" "$OUT/contract.log"
AUD=0; "$B" -b "$W\\build\\$CELL.blend" -P tools/recipe/audit.py -- "$W\\audit.json" > "$OUT/audit.log" 2>&1 || AUD=$?
[ -f "$OUT/audit.json" ] || { echo "audit did not run"; tail -20 "$OUT/audit.log"; exit 1; }
echo "audit exit $AUD (stage 4 reads the exit code as the problem count)"; [ "$AUD" = "0" ] || { echo "audit FAIL"; exit 1; }
"$B" -b "$W\\build\\$CELL.blend" -P tools/recipe/audit_selftest.py -- "$W\\audit_selftest" > "$OUT/audit_selftest.log" 2>&1 \
  && echo "audit_selftest exit 0" || { tail -20 "$OUT/audit_selftest.log"; echo "audit_selftest FAIL"; exit 1; }
# stage 5
T0=$(date +%s)
"$B" -b --factory-startup -P tools/blender/r209/bake_sheet.py -- "$W" none none "$CELL" "$RES" 4 > "$OUT/bake.log" 2>&1 || { echo "bake FAIL"; tail -20 "$OUT/bake.log"; exit 1; }
grep -m1 "Cycles device" "$OUT/bake.log" || true
echo "bake seconds $(( $(date +%s) - T0 ))"
cp "$OUT/bake.log" "$OUT/log_bake.txt"
$PY -c "import json;d=json.load(open(r'$W\\$CELL.json'));print('baked res', d['res'], 'parts', d['parts_res'], 'samples', d['samples'])"
"$B" -b "$W\\$CELL.blend" -P tools/recipe/detail_check.py -- "$W" "$CELL" "$R209_SHIP" > "$OUT/detail.log" 2>&1 || true
grep -E "^(PASS detail check|detail check FAIL|OPT-OUT)" "$OUT/detail.log" || true
grep -q "^PASS detail check" "$OUT/detail.log" || { echo "detail FAIL"; exit 1; }
# stage 7
"$B" -b "$W\\$CELL.blend" -P tools/recipe/export7.py -- "$R209_SHIP" "$W\\export\\$CODE" > "$OUT/export7.log" 2>&1 && echo "export7 exit 0" || { echo "export7 FAIL"; tail -20 "$OUT/export7.log"; exit 1; }
$PY -B tools/recipe/check_export.py "$R209_SHIP" "$W\\export\\$CODE" "src=$W" > "$OUT/check_export.log" 2>&1 && echo "check_export exit 0" \
  || { grep -E "PROBLEM|FAIL" "$OUT/check_export.log"; echo "check_export FAIL"; exit 1; }
$PY -B tools/recipe/check_export_selftest.py "$R209_SHIP" "$W\\export\\$CODE" "src=$W" > "$OUT/selftest.log" 2>&1 && echo "selftest exit 0" || { echo "selftest FAIL"; tail -20 "$OUT/selftest.log"; exit 1; }
grep -E "^PASS" "$OUT/check_export.log" "$OUT/selftest.log"
echo "PREFLIGHT PASS $SHIP"
