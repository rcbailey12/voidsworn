#!/bin/sh
# Issue 3975 (Phase 1A): one arm of the non-required Godot import cache shadow in checks.yml.
# Prepare Godot is untouched; this script never writes ci-godot-tree or ci-prepared-godot. See import_shadow.js.
# Needs GODOT (the engine from ci-prepared-godot), RUNNER_TEMP, and for arm runs SHADOW_BASELINE (the root that holds
# Prepare Godot's own godot/.godot) and SHADOW_CLOCK (the arm's start, before its cache restore).
# Issue 4086: the arm result JSON carries the explicit verdict fields from import_shadow.js finalize, and caches are packed
# and restored through prepare_godot.sh archive and restore (a sha256 manifest, a staged restore, no tracked file).
set -eu
case "${1:-}" in
  keys)
    # With an arm (winner or loser), also prints key= and prefix= for that arm's cache restore.
    engine=$(sha256sum < "$GODOT")
    if [ -n "${2:-}" ]; then set -- --arm "$2"; else set --; fi
    # No pipe: a failed hash must fail this step, not hide behind tee's exit status.
    values=$(node tools/ci/import_shadow.js keys --engine "${engine%% *}" "$@")
    printf '%s\n' "$values" | tee -a "${GITHUB_OUTPUT:-/dev/null}"
    ;;
  arm)
    arm=${2:-} tar=${3:-} flag=${4:-} matched=${5:-}
    case "$arm" in
      winner) label='Winner (import-inputs key + prefix)' ;;
      loser) label='Cheap-Test Loser (HEAD:godot + prefix)' ;;
      *) echo 'Usage: import_shadow.sh arm winner|loser TAR CACHE_HIT MATCHED_KEY' >&2; exit 2 ;;
    esac
    if [ -z "$tar" ]; then echo 'import_shadow.sh arm needs the cache archive path' >&2; exit 2; fi
    case "$matched" in *[!A-Za-z0-9._-]*) matched=unreadable ;; esac
    start=${SHADOW_CLOCK:-$(date +%s)}
    out="$RUNNER_TEMP/shadow-$arm"
    # Keep only this arm's archive on disk.
    for f in "$RUNNER_TEMP"/shadow-*.tar; do
      if [ "$f" != "$tar" ]; then rm -f -- "$f"; fi
    done
    # Start from the merged tree with no import state, so nothing from Prepare Godot or the other arm leaks in.
    reset() {
      rm -rf godot/.godot
      git ls-files --others -z -- ':(glob)godot/**/*.import' ':(glob)godot/**/*.uid' | xargs -0 -r rm -f --
    }
    reset
    hit=miss damaged=false refused=''
    if [ -f "$tar" ] && { [ "$flag" = true ] || [ -n "$matched" ]; }; then
      # Issue 4086: the same staged, manifest-verified restore as Prepare Godot. Nothing reaches godot/ unless the archive
      # is whole, matches its sha256 manifest, holds only import state and overwrites no tracked file.
      if refused=$(sh tools/ci/prepare_godot.sh restore "$tar"); then
        if [ "$flag" = true ]; then hit=exact; else hit=prefix; fi
      else
        # A truncated, damaged, foreign or pre-manifest cache degrades to the same cold import Prepare Godot runs.
        refused=$(printf '%s' "$refused" | tr -d '"\\' | tr -c '[:print:]' ' ')
        echo "::warning::Shadow $arm: the restored cache was refused (${refused:-no reason given}), so this arm imports cold."
        damaged=true
        reset
      fi
    fi
    if [ "$hit" = miss ]; then matched=''; fi
    rm -f -- "$tar"
    # A cache from another tree never overrides a tracked file: the merged tree's .import settings and .uid files win.
    git checkout -q -- godot
    # The same temporary .gdignore folders as prepare_godot.sh import.
    set --
    for dir in godot/fx/test godot/portraits/nemesis godot/portraits/alts godot/portraits/sheets; do
      if [ -d "$dir" ] && [ ! -e "$dir/.gdignore" ]; then
        touch "$dir/.gdignore"
        set -- "$@" "$dir/.gdignore"
      fi
    done
    trap 'if [ "$#" -gt 0 ]; then rm -f -- "$@"; fi' EXIT
    export XDG_DATA_HOME="$out-user"
    t0=$(date +%s)
    code=0
    timeout -k 10 600 "$GODOT" --headless --path godot --import > "$out-import.log" 2>&1 || code=$?
    import_s=$(($(date +%s) - t0))
    import=pass
    if [ "$code" -ne 0 ] || grep -q 'ERROR' "$out-import.log" || [ ! -d godot/.godot/imported ]; then
      import=fail
      grep -m 20 -n -E 'ERROR' "$out-import.log" || :
    fi
    load='not run (import failed)'
    if [ "$import" = pass ]; then
      if sh godot/tools/ci/check_godot_log.sh 120 "$out-load.log" \
          '^load all: [0-9]+ scripts, [0-9]+ scenes, 0 failed$' res://tools/ci/load_all.gd > "$out-load.result"; then
        load=pass
      else
        load=fail
        tail -40 "$out-load.log" || :
      fi
    fi
    total_s=$(($(date +%s) - start))
    # A comparison that cannot run is an incomplete one ({}), never a match.
    comparison=$(node tools/ci/import_shadow.js compare "$SHADOW_BASELINE" .) || comparison='{}'
    printf '{"label":"%s","arm":"%s","hit":"%s","damaged_archive":%s,"archive_refused":"%s","matched_key":"%s","import_exit":%s,"import":"%s","import_seconds":%s,"total_seconds":%s,"load":"%s","comparison":%s}\n' \
      "$label" "$arm" "$hit" "$damaged" "$refused" "$matched" "$code" "$import" "$import_s" "$total_s" "$load" "$comparison" > "$out.json"
    printf 'Shadow %s: cache %s, import %s s (exit %s), total %s s, load_all %s\n' \
      "$arm" "$hit" "$import_s" "$code" "$total_s" "$load"
    # Adds load_ok, comparison_complete, byte_exact, within_clean_envelope and baseline_agreement, and warns on a difference.
    node tools/ci/import_shadow.js finalize "$out.json" ||
      echo "::warning::Shadow $arm: the verdict fields could not be added (see the shadow summary table)."
    # main seeds this arm's cache only from a validated import, in the same layout as prepare_godot.sh pack.
    if [ "${SHADOW_PACK:-0}" = 1 ] && [ "$import" = pass ] && [ "$load" = pass ]; then
      sh tools/ci/prepare_godot.sh archive "$tar"
    fi
    # Same verdict as Prepare Godot: a failed import or load fails the arm (the step itself is continue-on-error).
    test "$import" = pass
    test "$load" = pass
    ;;
  *) echo 'Usage: import_shadow.sh keys [winner|loser] | arm winner|loser TAR CACHE_HIT MATCHED_KEY' >&2; exit 2 ;;
esac
