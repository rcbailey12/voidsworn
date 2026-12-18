#!/bin/sh
# Use the same honest log rule as the campaign runner when CI calls either route directly.
set -eu
case "${1:-}" in
  tree)
    exec sh godot/tools/ci/check_godot_log.sh 1800 "$RUNNER_TEMP/tree_handoff.log" \
      '^PASS: real campaign picks reach the battle for all six factions' res://campaign/test/tree_handoff_test.gd
    ;;
  reads)
    bad=0
    for check in hunter_read_test:'Hunter read: PASS' map_readonly_test:'Map read-only: PASS'; do
      name=${check%%:*}; pass=${check#*:}
      if sh godot/tools/ci/check_godot_log.sh 300 "$RUNNER_TEMP/$name.log" "^$pass" "res://campaign/test/$name.gd"; then
        printf '%s\n' "$pass" >> "$GITHUB_STEP_SUMMARY"
      else
        code=$?
        printf 'FAIL: %s, exit %s\n' "$name" "$code" | tee -a "$GITHUB_STEP_SUMMARY"
        bad=1
      fi
    done
    exit "$bad"
    ;;
  *) echo 'Usage: campaign_checks.sh tree|reads' >&2; exit 2 ;;
esac
