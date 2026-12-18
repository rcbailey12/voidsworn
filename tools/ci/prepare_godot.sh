#!/bin/sh
# Hosted prepare owns the import and load gate. Consumers only unpack the result.
set -eu
cache="$RUNNER_TEMP/ci-import.tar"
case "${1:-}" in
  key)
    # Git's tree includes names, contents and modes, including settings, assets, scripts and UIDs.
    # Include the actual engine and this script (import options and cache layout) in the exact key.
    project=$(git rev-parse HEAD:godot)
    recipe=$(git hash-object "$0")
    engine=$(sha256sum < "$GODOT")
    printf 'godot-import-exact-v1-%s-%s-%s\n' "$project" "$recipe" "${engine%% *}"
    ;;
  import)
    hit=miss
    if [ "${2:-}" = true ]; then
      # Issue 4086: an exact archive counts only when tar reads it to the end and it holds godot/.godot/imported. A
      # truncated, damaged or empty one must not end the job under set -e: wipe what it unpacked (godot/.godot and the
      # untracked sidecars a pack adds) and import cold, as on a miss. The cache key and namespace stay as they are.
      if tar --force-local -xf "$cache" && [ -d godot/.godot/imported ]; then
        hit=exact
      else
        echo '::warning::Prepare Godot: the exact import cache would not unpack (truncated, damaged or no godot/.godot/imported), so this run imports cold.'
        rm -rf godot/.godot
        git ls-files --others -z -- ':(glob)godot/**/*.import' ':(glob)godot/**/*.uid' | xargs -0 -r rm -f --
        hit=damaged
      fi
    fi
    # Read by the issue 3975 shadow: only an exact restore is a warm baseline.
    printf 'hit=%s\n' "$hit" >> "${GITHUB_OUTPUT:-/dev/null}"
    # Cache archives never include tracked .import files. Preserve any .gdignore already in the tree.
    set --
    for dir in godot/fx/test godot/portraits/nemesis godot/portraits/alts godot/portraits/sheets; do
      if [ -d "$dir" ] && [ ! -e "$dir/.gdignore" ]; then
        touch "$dir/.gdignore"
        set -- "$@" "$dir/.gdignore"
      fi
    done
    trap 'if [ "$#" -gt 0 ]; then rm -f -- "$@"; fi' EXIT
    start=$(date +%s)
    code=0
    timeout -k 10 600 "$GODOT" --headless --path godot --import > "$RUNNER_TEMP/import.log" 2>&1 || code=$?
    if [ "$hit" = damaged ]; then hit='damaged (imported cold)'; fi
    printf 'Asset import: cache %s, %s s, exit %s\n' "$hit" "$(($(date +%s) - start))" "$code" |
      tee -a "$GITHUB_STEP_SUMMARY"
    if grep -m 20 -n -E 'ERROR' "$RUNNER_TEMP/import.log"; then exit 1; fi
    test "$code" -eq 0
    test -d godot/.godot/imported
    ;;
  load)
    code=0
    sh godot/tools/ci/check_godot_log.sh 120 "$RUNNER_TEMP/load_all.log" \
      '^load all: [0-9]+ scripts, [0-9]+ scenes, 0 failed$' res://tools/ci/load_all.gd \
      > "$RUNNER_TEMP/load_all.result" || code=$?
    tee -a "$GITHUB_STEP_SUMMARY" < "$RUNNER_TEMP/load_all.result"
    if [ "$code" -ne 0 ]; then tail -80 "$RUNNER_TEMP/load_all.log"; fi
    exit "$code"
    ;;
  pack)
    # These adjacent sidecars link source paths to the imported files and provide generated UIDs.
    # Use -z for filename safety, and keep a plain tar so Actions can compress it once.
    list="$RUNNER_TEMP/ci-sidecars.z"
    git ls-files --others -z -- ':(glob)godot/**/*.import' ':(glob)godot/**/*.uid' > "$list"
    tar --force-local -cf "$cache" godot/.godot --null -T "$list"
    echo "$MERGED_TREE" > "$RUNNER_TEMP/ci-godot-tree"
    mkdir "$RUNNER_TEMP/ci-godot-bin"
    cp -p "$GODOT" "$RUNNER_TEMP/ci-godot-bin/godot"
    ;;
  *) echo 'Usage: prepare_godot.sh key|import [true|false]|load|pack' >&2; exit 2 ;;
esac
