#!/bin/sh
# Issue 1654 (R405): the campaign checks after the browser twin's retirement. Godot only; replaces run_parity_campaign.sh and
# run_nem_scenarios.sh in CI.   GODOT=/path/to/godot sh godot/campaign/test/run_campaign_checks.sh [first_seed] [last_seed]
# 1. the two table files carry current checksums (reseal_tables.gd check);
# 2. the seeded bot runs and the Hunter scenarios match the reviewed saved results (node/saved_campaign.js);
# 3. the saved-results shape self-test, then the Hunter read check and the map read-only check.
cd "$(dirname "$0")/../../.." || exit 1
T=godot/campaign/test; F=0; mkdir -p "$T/out" || exit 1
# The rules job still has its outer 30-minute deadline.
godot_check() { sh godot/tools/ci/check_godot_log.sh 1800 "$@"; }
godot_check "$T/out/reseal.log" '^PASS: reseal tables[[:space:]]*$' res://rules/tools/reseal_tables.gd -- check || F=$((F+1))
node "$T/node/saved_campaign.js" check "${1:-1}" "${2:-30}" || F=$((F+1))
SAVED_CAMPAIGN_SELFTEST=1 node "$T/node/saved_campaign.js" || F=$((F+1))
godot_check "$T/out/hunter_read.log" '^Hunter read: PASS' res://campaign/test/hunter_read_test.gd || F=$((F+1))
godot_check "$T/out/map_readonly.log" '^Map read-only: PASS' res://campaign/test/map_readonly_test.gd || F=$((F+1))
if [ $F -eq 0 ]; then echo "PASS: campaign checks (Godot only)"; else echo "FAIL: $F campaign check(s)"; exit 1; fi
