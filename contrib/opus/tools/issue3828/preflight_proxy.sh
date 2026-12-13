#!/bin/sh
# Issue 3828 copy of contrib/opus/tools/issue3794/preflight.sh: copies bake.log to log_bake.txt (check_export reads it, as on Colab),
# reports detail without stopping, and stops on check_export only for a problem other than the map-size floor (proxy res).
# Issue 3794 cloud baked pre-flight for one ship, the Colab runner's stage 5 and 7 checks:
# bake_sheet (RES, 4 samples), detail_check, export7, check_export src=job, check_export_selftest.
# usage: preflight.sh SHIP RES OUT REPO     (OUT must not exist: every run bakes its own blend)
# Needs a `blender` shim at $BLENDER (default /tmp/w/blender) that runs the pip bpy module on
# `-b [blend] -P script -- args` (blender_shim_run.py here), and $PY, a python with numpy and Pillow.
# Stops with a nonzero exit at the first failed step.
set -eu
SHIP=$1; RES=$2; OUT=$3; REPO=$4
B=${BLENDER:-/tmp/w/blender}; PY=${PY:-python3}
[ -e "$OUT" ] && { echo "refusing to reuse $OUT: give a fresh output folder"; exit 2; }
cd "$REPO"
SHA=$(git rev-parse HEAD); DIRTY=$(git status --porcelain -- tools | wc -l)
CELL=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
CODE=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['game_code'])")
export R209_SHIP="$REPO/tools/recipe/ships/$SHIP.json"
mkdir -p "$OUT"
echo "== $SHIP ($CODE) head $SHA (uncommitted tool files: $DIRTY) requested $RES"
$B -b -P tools/blender/r209/bake_sheet.py -- "$OUT" none none "$CELL" "$RES" 4 > "$OUT/bake.log" 2>&1 || { echo "bake FAIL"; exit 1; }
cp "$OUT/bake.log" "$OUT/log_bake.txt"
python3 -c "import json;d=json.load(open('$OUT/$CELL.json'));print('baked res', d['res'], 'parts', d['parts_res'], 'samples', d['samples'])"
$B -b "$OUT/$CELL.blend" -P tools/recipe/detail_check.py -- "$OUT" "$CELL" "$R209_SHIP" > "$OUT/detail.log" 2>&1 || true
grep -E "^(PASS detail check|detail check FAIL|OPT-OUT)" "$OUT/detail.log"
grep -q "^PASS detail check" "$OUT/detail.log" || echo "detail FAIL (proxy res, not fatal here)"
$B -b "$OUT/$CELL.blend" -P tools/recipe/export7.py -- "$R209_SHIP" "$OUT/export/$CODE" > "$OUT/export7.log" 2>&1 && echo "export7 exit 0" || { echo "export7 FAIL"; exit 1; }
$PY -B tools/recipe/check_export.py "$R209_SHIP" "$OUT/export/$CODE" "src=$OUT" > "$OUT/check_export.log" 2>&1 && CE=0 || CE=$?
echo "check_export exit $CE"; grep -E "PROBLEM" "$OUT/check_export.log" | grep -v "maps under the" && { echo "check_export FAIL beyond proxy res"; exit 1; } || true
$PY -B tools/recipe/check_export_selftest.py "$R209_SHIP" "$OUT/export/$CODE" "src=$OUT" > "$OUT/selftest.log" 2>&1 && echo "selftest exit 0" || { echo "selftest FAIL"; exit 1; }
grep -E "^PASS" "$OUT/check_export.log" "$OUT/selftest.log"
