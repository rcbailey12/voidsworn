#!/bin/sh
# From the repo root: sh godot/tools/ci/check_godot_log.sh SECONDS LOG PASS_REGEX SCRIPT [ARGS...]
# Godot can print its completion line and exit 0 even after an error, so any error line fails the check: SCRIPT ERROR,
# SHADER ERROR and the engine's own ERROR. All but SCRIPT ERROR count only at the start of a line, so a printed NO_ERROR
# is fine. Only "placeholder hull" is expected, on a checkout with no built ships.
error_lines() {
  awk '/SCRIPT ERROR/ { print NR ":" $0; next }
    /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+placeholder hull:[[:space:]]+[^[:space:]]+[[:space:]]*$/ { next }
    /^[[:space:]]*((USER|SCRIPT|SHADER)[[:space:]]+)?ERROR:/ { print NR ":" $0 }' "$log"
}
limit=$1 log=$2 completion=$3 script=$4
shift 4
code=0
timeout -k 10 "$limit" "${GODOT:-godot}" --headless --path godot --script "$script" "$@" > "$log" 2>&1 || code=$?
scan=0
errors=$(error_lines) || scan=$?
if [ "$code" -eq 0 ] && [ "$scan" -eq 0 ] && [ -z "$errors" ] && grep -m 1 -E "$completion" "$log"; then
  exit 0
fi
printf 'FAIL: %s, exit %s (need a clean log and %s; see %s)\n' "$script" "$code" "$completion" "$log"
grep -m 8 -nE '^FAIL' "$log" || :
[ -z "$errors" ] || printf '%s\n' "$errors" | head -n 8
if [ "$code" -ne 0 ]; then exit "$code"; fi
exit 1
