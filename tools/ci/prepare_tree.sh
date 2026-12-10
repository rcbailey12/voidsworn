#!/bin/sh
# Materialize the trusted planner's merge result without performing another merge.
set -eu
for sha in "$GITHUB_SHA" "$PINNED_MAIN" "$MERGED_TREE"; do
  if ! printf '%s\n' "$sha" | grep -Eq '^[a-f0-9]{40}$'; then
    echo 'Missing or invalid SHA from the check plan.' >&2
    exit 1
  fi
done
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"

if [ "$GITHUB_REF" = refs/heads/main ]; then
  test "$GITHUB_SHA" = "$PINNED_MAIN"
  if [ "$(git rev-parse --is-shallow-repository)" = true ] && ! git rev-parse -q --verify "$PINNED_MAIN~1^{commit}" >/dev/null 2>&1; then
    fetch_main_parent() {
      git fetch -q --no-tags --filter=blob:none --depth=2 origin "$PINNED_MAIN"
    }
    if ! fetch_main_parent; then sleep 5; fetch_main_parent; fi
  fi
  if git rev-parse -q --verify "$PINNED_MAIN~1^{commit}" >/dev/null 2>&1; then
    allow_entry=$(git ls-tree "$PINNED_MAIN~1" -- contrib/opus/tools/vfx_legacy_stub_allowlist.json)
    if [ -n "$allow_entry" ]; then
      git show "$PINNED_MAIN~1:contrib/opus/tools/vfx_legacy_stub_allowlist.json" >/dev/null
    fi
  fi
  merged=$PINNED_MAIN
else
  fetch_main() {
    if [ "$(git rev-parse --is-shallow-repository)" = true ]; then set -- --unshallow; else set --; fi
    git fetch -q --no-tags --filter=blob:none "$@" origin "$PINNED_MAIN"
  }
  if ! fetch_main; then sleep 5; fetch_main; fi
  test "$(git rev-parse FETCH_HEAD)" = "$PINNED_MAIN"
  git index-pack --stdin < "$RUNNER_TEMP/ci-merge.pack"
  test "$(git cat-file -t "$MERGED_TREE")" = tree
  if git merge-base --is-ancestor "$PINNED_MAIN" "$GITHUB_SHA"; then
    merged=$GITHUB_SHA
  elif git merge-base --is-ancestor "$GITHUB_SHA" "$PINNED_MAIN"; then
    merged=$PINNED_MAIN
  else
    merged=$(git -c user.name=checks -c user.email=checks@users.noreply.github.com -c commit.gpgsign=false \
      commit-tree "$MERGED_TREE" -p "$GITHUB_SHA" -p "$PINNED_MAIN" -m 'Prepared check tree')
  fi
fi
test "$(git rev-parse "$merged^{tree}")" = "$MERGED_TREE"
git checkout -q --detach "$merged"
git update-ref refs/remotes/origin/main "$PINNED_MAIN"
printf 'Prepared tree %s from event %s and pinned main %s\n' "$MERGED_TREE" "$GITHUB_SHA" "$PINNED_MAIN"
