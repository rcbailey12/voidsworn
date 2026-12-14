#!/bin/sh
# Issue 3953: stage 5 bake only (bake_sheet RES, 4 samples; OptiX GPU, or CPU with CPU=1), for the before/after proof renders.
# usage: bake_only.sh REPO OUTROOT RES SHIP [SHIP ...]   ($BLENDER: blender.exe). One folder per ship under OUTROOT.
set -u
REPO=$1; OUTROOT=$2; RES=$3; shift 3
B=${BLENDER:?set BLENDER}; [ "${CPU:-0}" = 1 ] && export CUDA_VISIBLE_DEVICES=-1
cd "$REPO"
for SHIP in "$@"; do
  OUT="$OUTROOT/$SHIP"; mkdir -p "$OUT"; W=$(cygpath -w "$OUT")
  CELL=$(python -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
  export R209_SHIP="$(cygpath -w "$REPO/tools/recipe/ships/$SHIP.json")"
  T0=$(date +%s)
  "$B" -b --factory-startup -P tools/blender/r209/bake_sheet.py -- "$W" none none "$CELL" "$RES" 4 > "$OUT/bake.log" 2>&1 \
    && echo "BAKED $SHIP $CELL $(( $(date +%s) - T0 ))s" || { echo "BAKE FAIL $SHIP"; tail -5 "$OUT/bake.log"; }
done
