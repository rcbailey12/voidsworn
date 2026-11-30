#!/bin/sh
# Issue 2418: the done-when checks on an experiment bake, run in the variant's own mirror (run_variant.sh made it): stage 5's
# detail_check (the 1517 floor, never relaxed), the stage 7 export from the painted blend at the cruiser map size (2048), then
# check_export with the lossless gate (src=JOB) and its self-test, the same calls as tools/recipe/7_export.bat.
# usage: sh check_variant.sh PY NAME OUT        (OUT holds S10.blend from run_variant.sh NAME)
set -e
PY=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); NAME=$2; OUT=$(cd "$3" && pwd)
M=${MIRRORS:-/home/user/mirrors}/$NAME
SHIM=$(cd "$(dirname "$0")/../../../tools/issue1414" && pwd)/blender_shim.py
cd "$M"; SHIP=tools/recipe/ships/voidsworn_S10.json
"$PY" "$SHIM" -b "$OUT/S10.blend" -P tools/recipe/detail_check.py -- "$OUT" S10 "$SHIP" > "$OUT/log_detail.txt" 2>&1 || true
grep -E "detail check" "$OUT/log_detail.txt" | tail -1
"$PY" "$SHIM" -b "$OUT/S10.blend" --python-exit-code 1 -P tools/recipe/export7.py -- "$SHIP" "$OUT/export" maps=2048 > "$OUT/log_export.txt" 2>&1 || { tail -5 "$OUT/log_export.txt"; echo 'FAILED: stage 7 export'; exit 1; }
"$PY" tools/recipe/check_export.py "$SHIP" "$OUT/export" "src=$OUT" > "$OUT/log_check.txt" 2>&1 || { tail -5 "$OUT/log_check.txt"; echo 'FAILED: check_export'; exit 1; }
tail -1 "$OUT/log_check.txt"
"$PY" tools/recipe/check_export_selftest.py "$SHIP" "$OUT/export" "src=$OUT" > "$OUT/log_export_selftest.txt" 2>&1 || { tail -5 "$OUT/log_export_selftest.txt"; echo 'FAILED: check_export_selftest'; exit 1; }
echo 'PASS check_export and its self-test'
