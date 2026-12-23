#!/bin/sh
# Hosted prepare owns the import and load gate. Consumers only unpack the result.
set -eu
cache="$RUNNER_TEMP/ci-import.tar"
# Issue 4086: every archive carries a sha256 line for each file it holds, and a restore unpacks it into a staging folder
# first. Nothing reaches godot/ until the manifest proves the payload whole, intact and limited to import state.
manifest=godot/.godot/ci_import_manifest.sha256
tracked_meta=godot/.godot/ci_import_tracked_meta.json
stage="$RUNNER_TEMP/ci-import-stage"
sums="$RUNNER_TEMP/ci-import-stage.sha256"
paths="$RUNNER_TEMP/ci-import-stage.paths"

# Manifest lines for the NUL-separated paths on stdin: "<sha256>  <path>" ("<sha256> *<path>" from Git for Windows),
# one per file, sorted bytewise. Pack and restore run on the same platform, so the two always compare byte for byte.
payload_sums() {
  LC_ALL=C sort -zu | xargs -0 -r sha256sum --
}

# write_archive TAR: godot/.godot, tracked .import metadata (for partial-restore invalidation), untracked .import/.uid
# sidecars, and the sha256 manifest of all of them.
write_archive() {
  list="$RUNNER_TEMP/ci-sidecars.z"
  git ls-files --others -z -- ':(glob)godot/**/*.import' ':(glob)godot/**/*.uid' > "$list"
  rm -f "$manifest" "$tracked_meta"
  node tools/ci/import_shadow.js write-meta "$tracked_meta" >/dev/null
  { find godot/.godot -type f -print0; cat "$list"; } | payload_sums > "$sums"
  mv "$sums" "$manifest"
  tar --force-local -cf "$1" godot/.godot --null -T "$list"
}

# Prints why an archive is refused (one line) and clears the staging folder.
refuse() {
  echo "$1"
  rm -rf "${stage:?}" "$sums" "$paths"
}

# verified_restore TAR: unpack into the staging folder and promote it into godot/ only when tar read the whole archive,
# it holds only godot/, its manifest matches every staged file (no missing, extra or changed file), every file is import
# state (godot/.godot or a .import or .uid sidecar) and none is tracked. Returns 1 with godot/ untouched otherwise.
# Every check is explicit, so it behaves the same with or without set -e (callers run it as a condition).
verified_restore() {
  rm -rf "${stage:?}" "$sums" "$paths"
  if ! mkdir -p "$stage"; then refuse 'no staging folder'; return 1; fi
  if ! [ -f "$1" ]; then refuse 'no archive on disk'; return 1; fi
  if ! tar --force-local -xf "$1" -C "$stage" >&2; then refuse 'tar could not read it to the end'; return 1; fi
  if [ "$(cd "$stage" && find . -mindepth 1 -maxdepth 1)" != ./godot ]; then
    refuse 'its top level is not exactly godot/'; return 1
  fi
  if [ -n "$(find "$stage" ! -type f ! -type d)" ]; then refuse 'it holds links or special files'; return 1; fi
  if ! [ -f "$stage/$manifest" ]; then
    refuse 'it has no sha256 manifest (packed before issue 4086 or by another tool)'; return 1
  fi
  if ! [ -d "$stage/godot/.godot/imported" ]; then refuse 'it has no godot/.godot/imported'; return 1; fi
  # GNU tar exits 0 on an archive cut at a member boundary, and a flipped bit inside a member is still valid tar.
  if ! (cd "$stage" && find godot -type f ! -path "$manifest" -print0 | payload_sums) > "$sums"; then
    refuse 'its files could not be hashed'; return 1
  fi
  if ! cmp -s "$sums" "$stage/$manifest"; then
    refuse 'its files do not match its sha256 manifest (damaged, truncated, missing or extra files)'; return 1
  fi
  if grep -v -q -E '^[0-9a-f]{64} [ *]godot/' "$sums"; then
    refuse 'its manifest has an escaped or unreadable line'; return 1
  fi
  if ! sed 's/^[0-9a-f]\{64\} [ *]//' "$sums" > "$paths"; then refuse 'its manifest could not be read'; return 1; fi
  if grep -v -q -E '^godot/\.godot/|^godot/.+\.(import|uid)$' "$paths"; then
    refuse 'it holds files outside godot/.godot that are not .import or .uid sidecars'; return 1
  fi
  # A cache never overrides a tracked file: the merged tree's own .import settings and .uid files win.
  if git ls-files -z -- godot | tr '\0' '\n' | LC_ALL=C sort | LC_ALL=C comm -12 - "$paths" | grep -q .; then
    refuse 'it would overwrite tracked files'; return 1
  fi
  rm -f "$stage/$manifest"
  rm -rf godot/.godot
  if ! mv "$stage/godot/.godot" godot/.godot; then refuse 'godot/.godot could not be moved into place'; return 1; fi
  if ! cp -R -p "$stage/godot/." godot/; then refuse 'the sidecars could not be copied into place'; return 1; fi
  rm -rf "${stage:?}" "$sums" "$paths"
}

case "${1:-}" in
  key)
    # Issue 4360: hash import inputs (not HEAD:godot) via import_shadow.js, with an importer-aware restore-keys prefix
    # that includes engine sha256, recipe scripts, project.godot, .gdignore, godot/addons/**, and tracked .import scripts.
    engine=$(sha256sum < "$GODOT")
    values=$(node tools/ci/import_shadow.js keys --engine "${engine%% *}" --arm winner)
    key=$(printf '%s\n' "$values" | sed -n 's/^key=//p')
    prefix=$(printf '%s\n' "$values" | sed -n 's/^prefix=//p')
    if [ -z "$key" ] || [ -z "$prefix" ]; then
      echo 'prepare_godot.sh key: failed to derive import-inputs key and prefix' >&2
      exit 1
    fi
    if [ "${2:-}" = --github-output ]; then
      printf 'key=%s\nprefix=%s\n' "$key" "$prefix" | tee -a "${GITHUB_OUTPUT:-/dev/null}"
    else
      printf '%s\n' "$key"
      if [ -n "${GITHUB_OUTPUT:-}" ]; then
        printf 'key=%s\nprefix=%s\n' "$key" "$prefix" >> "$GITHUB_OUTPUT"
      fi
    fi
    ;;
  import)
    hit=miss
    cache_hit="${2:-}"
    matched_key="${3:-}"
    wipe_import_state() {
      rm -rf godot/.godot
      git ls-files --others -z -- ':(glob)godot/**/*.import' ':(glob)godot/**/*.uid' | xargs -0 -r rm -f --
    }
    if [ "${COLD_IMPORT_CONTROL:-0}" = 1 ] || [ "$cache_hit" = cold ]; then
      wipe_import_state
      hit=cold-control
    elif [ "$cache_hit" = true ]; then
      # Issue 4086: an exact archive counts only when verified_restore accepts it. A truncated, damaged, foreign or
      # pre-manifest one must not end the job under set -e or leave partial state: wipe any import state and import
      # cold, as on a miss.
      if why=$(verified_restore "$cache"); then
        rm -f "$tracked_meta"
        hit=exact
      else
        echo "::warning::Prepare Godot: the exact import cache was refused ($why), so this run imports cold."
        wipe_import_state
        hit=damaged
      fi
    elif [ -n "$matched_key" ]; then
      # Issue 4360 (Artoo review): verify prefix (partial) archives through verified_restore too, then prune outputs for
      # changed tracked .import files and removed/renamed assets before running incremental Godot --import.
      if why=$(verified_restore "$cache"); then
        if prune_out=$(node tools/ci/import_shadow.js prune-partial "$tracked_meta" 2>&1); then
          rm -f "$tracked_meta"
          echo "Prepare Godot: $prune_out"
          hit=partial
        else
          echo "::warning::Prepare Godot: the partial import cache failed metadata prune ($prune_out), so this run imports cold."
          wipe_import_state
          hit=damaged
        fi
      else
        echo "::warning::Prepare Godot: the partial import cache was refused ($why), so this run imports cold."
        wipe_import_state
        hit=damaged
      fi
    fi
    # Keep cold (miss, damaged, cold-control), partial and exact measurements strictly separate.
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
    label="$hit"
    if [ "$hit" = damaged ]; then label='damaged (imported cold)'; fi
    if [ "$hit" = cold-control ]; then label='cold-control (imported cold)'; fi
    printf 'Asset import: cache %s, %s s, exit %s\n' "$label" "$(($(date +%s) - start))" "$code" |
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
    write_archive "$cache"
    echo "$MERGED_TREE" > "$RUNNER_TEMP/ci-godot-tree"
    mkdir -p "$RUNNER_TEMP/ci-godot-bin"
    cp -p "$GODOT" "$RUNNER_TEMP/ci-godot-bin/godot"
    ;;
  archive|restore)
    if [ -z "${2:-}" ]; then echo "Usage: prepare_godot.sh $1 TAR" >&2; exit 2; fi
    # The issue 3975 shadow packs its seeds in the same layout, manifest included, and restores its caches the same way:
    # restore prints the reason and exits 1 when it refuses an archive.
    if [ "$1" = archive ]; then
      write_archive "$2"
    elif verified_restore "$2"; then
      rm -f "$tracked_meta"
    else
      exit 1
    fi
    ;;
  *) echo 'Usage: prepare_godot.sh key [--github-output]|import [true|false|cold] [matched_key]|load|pack|archive TAR|restore TAR' >&2; exit 2 ;;
esac
