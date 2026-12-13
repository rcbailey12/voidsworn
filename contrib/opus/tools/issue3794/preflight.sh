#!/bin/sh
# usage: pre.sh SHIP RES OUT REPO  -> bake (if no blend), detail, export7, check_export, selftest
SHIP=$1; RES=$2; OUT=$3; REPO=$4
cd $REPO
CELL=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['cell'])")
CODE=$(python3 -c "import json;print(json.load(open('tools/recipe/ships/$SHIP.json'))['game_code'])")
export R209_SHIP=$REPO/tools/recipe/ships/$SHIP.json
B=/tmp/w/blender; PY="env LD_LIBRARY_PATH=/tmp/V/lib/python3.11/site-packages/bpy/lib /tmp/V/bin/python"
[ -f $OUT/$CELL.blend ] || /tmp/w/bake.sh $SHIP $RES 4 $OUT $REPO > /dev/null
echo "== $SHIP ($CODE) at $RES"
grep -E "^(PASS|detail check FAIL|OPT-OUT)" $OUT/detail.log
$B -b $OUT/$CELL.blend -P tools/recipe/export7.py -- $R209_SHIP $OUT/export/$CODE > $OUT/export7.log 2>&1; echo "export7 exit $?"; grep -v "^Fra" $OUT/export7.log | tail -2 | cut -c1-300
$PY -B tools/recipe/check_export.py $R209_SHIP $OUT/export/$CODE src=$OUT > $OUT/check_export.log 2>&1; echo "check_export exit $?"; grep -E "PASS|FAIL" $OUT/check_export.log | tail -4 | cut -c1-300
$PY -B tools/recipe/check_export_selftest.py $R209_SHIP $OUT/export/$CODE src=$OUT > $OUT/selftest.log 2>&1; echo "selftest exit $?"; grep -E "PASS|FAIL" $OUT/selftest.log | tail -2 | cut -c1-300
