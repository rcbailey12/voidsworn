#!/bin/sh
# From the repo root: sh godot/tools/ci/check_godot_log.sh SECONDS LOG PASS_REGEX SCRIPT [ARGS...]
# Godot can print its completion line and exit 0 even after a script error.
limit=$1 log=$2 completion=$3 script=$4
shift 4
code=0
timeout -k 10 "$limit" "${GODOT:-godot}" --headless --path godot --script "$script" "$@" > "$log" 2>&1 || code=$?
scan=0
grep -qm 1 -F 'SCRIPT ERROR' "$log" || scan=$?
if [ "$code" -eq 0 ] && [ "$scan" -eq 1 ] && grep -m 1 -E "$completion" "$log"; then
  exit 0
fi
printf 'FAIL: %s, exit %s (need a clean log and %s; see %s)\n' "$script" "$code" "$completion" "$log"
grep -m 8 -nE '^FAIL|SCRIPT ERROR' "$log" || :
if [ "$code" -ne 0 ]; then exit "$code"; fi
exit 1
