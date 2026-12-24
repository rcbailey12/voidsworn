#!/bin/sh
# Godot-only rules safety net. Node only splits files and supervises processes.
# With no options, every battle runs with the cache off and must match saved/results.json. The Godot rules job proves cache on.
# --sweep, --scenarios and --both-arms run cache on and cache off and compare the two.
# GODOT=/path/to/godot sh godot/rules/test/safety/run_cache_check.sh [options]
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec node "$HERE/run_cache_check.js" "$@"
