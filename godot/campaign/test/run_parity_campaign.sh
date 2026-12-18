#!/bin/sh
# G3 campaign parity, cloud / Linux twin of tools/pc/parity_campaign.bat. Same steps, same PASS/FAIL.
#   GODOT=/path/to/godot sh godot/campaign/test/run_parity_campaign.sh [first_seed] [last_seed]     (default seeds 1 to 24)
# 1. checks the two table files carry current checksums (reseal_tables.gd check). Since R405 (issue 1654) the tables are
#    edited by hand and resealed, never re-exported from the frozen root game files (issue 4084);
# 2. Node plays each seeded run with the root JS files (golden/), Godot plays the same runs (out/);
# 3. compares them step by step and prints PASS, or the first step and field that differ.
cd "$(dirname "$0")"; T=$(pwd); P=$(cd ../.. && pwd); G="${GODOT:-godot}"; F=0; A=${1:-1}; Z=${2:-24}
# Node guard (issue 357): the rules math targets V8 in Node 22; another major gives a false parity failure.
NV=$(node -p "process.versions.node" 2>/dev/null)
case "$NV" in
  22.*) : ;;
  *) echo "FAIL: Node major 22 is required, found ${NV:-no node}; use the bundled Node 22 at voidsworn_test/node/node.exe."; exit 1 ;;
esac
mkdir -p golden out
"$G" --headless --path "$P" --script res://rules/tools/reseal_tables.gd -- check > out/reseal.log 2>&1
if grep -q '^PASS: reseal tables' out/reseal.log; then echo "  tables: PASS (checksums current)"; else echo "  tables: FAIL (a table checksum is stale: run godot --headless --path godot --script res://rules/tools/reseal_tables.gd)"; F=$((F+1)); fi
SEEDS=$(seq "$A" "$Z")
for s in $SEEDS; do node node/golden_campaign.js "$s" "golden/c$s.jsonl" > /dev/null || { echo "  seed $s: the JS run did not finish"; F=$((F+1)); }; done
"$G" --headless --path "$P" --script res://campaign/test/parity_campaign.gd -- "$T/out" $SEEDS > out/godot.log 2>&1
grep -E "SCRIPT ERROR|ERROR:" out/godot.log | head -5
N=0
for s in $SEEDS; do N=$((N+1))
  if [ ! -f "out/c$s.jsonl" ]; then echo "  seed $s: FAIL (Godot wrote nothing; see godot/campaign/test/out/godot.log)"; F=$((F+1)); continue; fi
  if node node/compare_campaign.js "golden/c$s.jsonl" "out/c$s.jsonl" > out/cmp.txt; then echo "  seed $s: $(cat out/cmp.txt)"; rm -f "out/c$s.jsonl" "golden/c$s.jsonl"; else echo "  seed $s: $(cat out/cmp.txt)"; F=$((F+1)); fi
  done
# issue 374: one cross-twin check of the save hand-off at a fixed seed and step count. The one-line ruling on the
# by-design split and the record-by-record comparison are inside the script.
if node node/cross_twin_handoff_test.js "$G" 1 40; then :; else F=$((F+1)); fi
if [ $F -eq 0 ]; then echo "PASS: the Godot campaign matches the game on all $N seeded runs, and the cross-twin save hand-off check passes."; else echo "FAIL: $F check(s) differ."; exit 1; fi
