#!/bin/sh
# Issue 3953 preflight on a Windows PC with the real Blender 4.5.14 (Git Bash). The bake uses the RTX 5080 through OptiX
# (bake_sheet's configure_cycles_device), so run it only while gpu_go.txt reads "GPU cleared" and the GPU queue is empty
# (RULEBOOK 3.4; the Board cleared this issue's GPU runs on Dec 14 2026). CPU=1 in the environment hides the card instead. The Colab runner's stage 4 to 7 steps for one sheet ship, with
# the runner's own arguments (tools/colab/colab_bake_runner.py ship_steps): build, contract, audit, audit_selftest, stack_cover,
# bake (RES, 4 samples), surface, detail, paint_guard, export7, check_export, check_export_selftest.
# usage: preflight.sh SHIP RES OUT REPO     (OUT must not exist). $BLENDER: blender.exe; $PY: python with numpy and Pillow.
# Stops with a nonzero exit at the first failed step.
set -eu
SHIP=$1; RES=$2; OUT=$3; REPO=$4
B=${BLENDER:?set BLENDER to blender.exe}; PY=${PY:-python}
[ -e "$OUT" ] && { echo "refusing to reuse $OUT: give a fresh output folder"; exit 2; }
[ "${CPU:-0}" = 1 ] && export CUDA_VISIBLE_DEVICES=-1
cd "$REPO"
SHA=$(git rev-parse HEAD); DIRTY=$(git status --porcelain -- tools | wc -l)
CELL=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
CODE=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['game_code'])")
FAC=$($PY -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['faction'])")
export R209_SHIP="$(cygpath -w "$REPO/tools/recipe/ships/$SHIP.json")"
export R209_HULL=sheet_hull
mkdir -p "$OUT/build"; W=$(cygpath -w "$OUT")
BL="$B -b --factory-startup --python-exit-code 1"
step() {   # step NAME PROOF_REGEX CMD...   (PROOF_REGEX empty: the exit code alone)
  n=$1; pr=$2; shift 2
  if "$@" > "$OUT/$n.log" 2>&1; then
    if [ -n "$pr" ] && ! grep -Eq "$pr" "$OUT/$n.log"; then echo "$n FAIL (no proof line /$pr/)"; tail -15 "$OUT/$n.log"; exit 1; fi
    echo "$n ok"
  else
    echo "$n FAIL"; tail -25 "$OUT/$n.log"; exit 1
  fi
}
echo "== $SHIP ($CODE, $CELL) head $SHA (uncommitted tool files: $DIRTY) requested $RES"
step build '\[209\] \{' $BL -P tools/blender/r209/sheet_hull.py -- "$W\\build" "$CELL"
step contract '' $BL -P tools/recipe/sheet_contract_selftest.py -- "$R209_SHIP" "$W\\build"
grep -E "PASS|^ok" "$OUT/contract.log" | tail -3 || true
step audit '' $BL "$W\\build\\$CELL.blend" -P tools/recipe/audit.py -- "$W\\audit.json"
step audit_selftest '' $BL "$W\\build\\$CELL.blend" -P tools/recipe/audit_selftest.py -- "$W\\audit_selftest"
step stack_cover '' $BL -P tools/recipe/stack_cover_selftest.py -- "$FAC"
T0=$(date +%s)
step bake "\\[209\\] $CELL \\{" $BL -P tools/blender/r209/bake_sheet.py -- "$W" none none "$CELL" "$RES" 4
echo "bake seconds $(( $(date +%s) - T0 ))"
$PY -c "import json;d=json.load(open(r'$W\\$CELL.json'));print('baked res', d['res'], 'parts', d['parts_res'], 'samples', d['samples'])"
step surface 'PASS surface check' $BL "$W\\$CELL.blend" -P tools/recipe/surface_check.py -- "$W\\surface"
step detail '^PASS detail check' $BL "$W\\$CELL.blend" -P tools/recipe/detail_check.py -- "$W" "$CELL" "$R209_SHIP"
grep -E "^(PASS detail check|detail check FAIL|OPT-OUT)" "$OUT/detail.log" || true
step guard '' $PY -B tools/recipe/paint_guard.py export "$W\\$CELL.blend"
step export7 '' $BL "$W\\$CELL.blend" -P tools/recipe/export7.py -- "$R209_SHIP" "$W\\export\\$CODE"
step check_export "PASS $CODE game export" $PY -B tools/recipe/check_export.py "$R209_SHIP" "$W\\export\\$CODE" "src=$W"
step check_export_selftest 'PASS the export check fails when it should' $PY -B tools/recipe/check_export_selftest.py "$R209_SHIP" "$W\\export\\$CODE" "src=$W"
grep -hE "^PASS" "$OUT/check_export.log" "$OUT/check_export_selftest.log"
echo "PREFLIGHT PASS $SHIP"
