#!/bin/sh
# Issue 2418 scale-split experiment: bake V16_37 with the experiment's copies of the Sunward kit files, never the live kit.
# Builds a throwaway mirror of the repo under MIRRORS (links to everything, a copy of tools/), lays the experiment's
# kits/voidsworn/*.py over tools/blender/kits/voidsworn/ there, bakes stage 5 (bake_sheet.py) and renders the 2410 cameras.
# usage: sh run_variant.sh PY NAME KITDIR OUT [RES=1024] [SAMPLES=8]
#   PY the bpy venv python; NAME a mirror name (one per agent, so agents never share a mirror); KITDIR a folder holding
#   parts.py and stack.py, and optionally voidsworn_S10.py (the experiment copies, or an agent's own sandbox copy); OUT where CELL.blend and pictures go
set -e
PY=$1; NAME=$2; KITDIR=$(cd "$3" && pwd); OUT=$4; RES=${5:-1024}; SAMP=${6:-8}
REPO=$(cd "$(dirname "$0")/../../../../.." && pwd)
MIRRORS=${MIRRORS:-/home/user/mirrors}
M=$MIRRORS/$NAME
rm -rf "$M"; mkdir -p "$M"
# every top-level entry is a link to the real repo (read only for a bake), except tools/, which is a copy the overlay changes
for e in "$REPO"/* ; do [ "$(basename "$e")" = tools ] || ln -s "$e" "$M/$(basename "$e")"; done
cp -r "$REPO/tools" "$M/tools"
for f in parts.py stack.py; do [ -f "$KITDIR/$f" ] && cp "$KITDIR/$f" "$M/tools/blender/kits/voidsworn/$f"; done
# the form agent's copy of the build sheet (masses and plates), when the kit folder holds one
[ -f "$KITDIR/voidsworn_S10.py" ] && cp "$KITDIR/voidsworn_S10.py" "$M/tools/blender/build_sheets/ships/voidsworn_S10.py"
true
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
cd "$M"
R209_SHIP=tools/recipe/ships/voidsworn_S10.json "$PY" tools/blender/r209/bake_sheet.py -- "$OUT" x x S10 "$RES" "$SAMP" > "$OUT/bake.log" 2>&1 || { tail -30 "$OUT/bake.log"; exit 1; }
echo "baked $OUT/S10.blend"
