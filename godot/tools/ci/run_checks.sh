#!/bin/sh
# Runs the headless Godot checks (issue 359 part b): the rows of godot/tools/ci/godot_checks.txt plus every plain *_check.gd
# and *_test.gd under godot/**/test/ (issue 4408; tools/ci/godot_registry.js makes the full list). GitHub runs it; so can any
# Linux checkout with Godot 4.7.2:   GODOT=/path/to/godot sh godot/tools/ci/run_checks.sh [name ...]
# First it proves the list is whole: every .gd file under godot/**/test/ is on it once, every listed file exists, and no
# check with a recorded time has gone without a removed| row.
# Then GODOT_SHARD_JOBS (default 3) headless checks run at a time, each with its own user dir, log and time limit. A check fails on a non-zero
# exit, on the time limit, or on any SCRIPT ERROR line in its log. A reported skip also fails on refs/heads/main.
# Starts the longest recorded checks first (issue 4463), prints results in list order and exits 1 on any failure.
# Passing and plan-only shards remove their own scratch. Failed shards keep full logs and profiles alongside the excerpts.
# The list (or the shard's part of it) also has a time budget (GODOT_CHECKS_BUDGET, 1080 s; GitHub sets 600 s per
# shard. One job took 921 s for 155 checks on Nov 22 2026, up from about 200 s; the budget went from 780 s to 1080 s when
# PR 1329 tipped it over): a check gets 300 s or what is left of the budget, whichever is less, and a check the budget
# never reached is a FAIL, never a quiet skip. So this script always ends well inside the job's 25 minute limit, and a red job stays red instead of being
# cancelled (a script that does not compile makes several checks sit until their limit: commit 138ff38, 1020 s).
# SHARD=i/n (issue 1430) runs only shard i of n. Every shard makes the same plan: the headless lines, slowest first by
# godot/tools/ci/godot_check_times.txt (10 s when a check is not there), each given to the shard with the least time so
# far, so every headless check lands in exactly one shard. Shard 1 also runs the list proof. GitHub runs the shard matrix
# in parallel, each with its own budget. GODOT_CHECKS_PLAN=1 prints the plan and stops (no Godot needed).
run_godot() {
  godot_limit=$1 godot_engine=$2
  shift 2
  # Give the engine an absolute log path as well as a private user directory.
  set -- timeout -k 10 "$godot_limit" "$godot_engine" --log-file "$xdg/godot.log" "$@"
  if [ "$PTY" != 1 ]; then
    XDG_DATA_HOME="$xdg" APPDATA="$xdg" LOCALAPPDATA="$xdg" "$@"
    return
  fi
  # script takes one command string, so single-quote every word. The time limit stays inside, next to the engine.
  godot_cmd=exec
  for word in "$@"; do godot_cmd="$godot_cmd '$(printf '%s' "$word" | sed "s/'/'\\\\''/g")'"; done
  XDG_DATA_HOME="$xdg" APPDATA="$xdg" LOCALAPPDATA="$xdg" SHELL=/bin/sh \
    script -qec "$godot_cmd < /dev/null" /dev/null > "$T/logs/$name.tty" 2>&1
  godot_code=$?
  # On a terminal, lines end in CR LF and Godot colours its errors.
  LC_ALL=C sed 's/\r//g; s/\x1b\[[0-9;]*m//g' "$T/logs/$name.tty" && rm -f "$T/logs/$name.tty"
  return "$godot_code"
}

scratch() {
  # On the Windows sandbox, realpath cannot stat some ancestors of the checkout.
  node --preserve-symlinks-main "$P/tools/ci/check_scratch.js" "$@"
}

failure_excerpt() {
  awk '
    function keep(num, text) {
      if (num && !(num in kept) && count < 8) { kept[num] = text; count++ }
    }
    tolower($0) ~ /placeholder hull:/ || /^[[:space:]]*$/ { next }
    {
      fail = $0 ~ /FAIL/
      if (!first_script && (/SCRIPT ERROR/ || /SHADER ERROR/ || /(Parse|Compile) Error/ || /Failed to load script/)) { first_script = NR; script_text = $0 }
      miss = $0 ~ /^[[:space:]]*MISS([:[:space:]]|$)/
      # Some checks print "FAIL detail" and end with a separate "check: FAIL (count)" summary.
      assertion = tolower($0) ~ /assertion/ || $0 ~ /^[[:space:]]*FAIL([: ]|$)/
      if (!fail && !miss && !assertion && /leaked|still in use/) next
      slot = ++seen % 3
      tail_num[slot] = NR
      tail_text[slot] = $0
      if (fail) { last_fail = NR; fail_text = $0 }
      if (assertion) { last_assert = NR; assert_text = $0 }
      if (miss) {
        if (!first_miss) { first_miss = NR; first_text = $0 }
        last_miss = NR; miss_text = $0
      }
      if (fail || assertion || miss) {
        if (n < 8) { first[++n] = NR; line[n] = $0 }
      } else if (errors < 8 && /ERROR/) {
        error_num[++errors] = NR
        error_text[errors] = $0
      }
    }
    END {
      # Reserve useful evidence before filling spare lines with early diagnostics.
      keep(last_fail, fail_text)
      keep(first_script, script_text)
      keep(last_assert, assert_text)
      keep(first_miss, first_text)
      keep(last_miss, miss_text)
      if (!last_fail) for (i in tail_num) keep(tail_num[i], tail_text[i])
      for (i = 1; i <= n; i++) keep(first[i], line[i])
      for (i = 1; i <= errors; i++) keep(error_num[i], error_text[i])
      for (i = 1; i <= NR; i++) if (i in kept) print "    " kept[i]
    }' "$1"
}

engine_errors() {
  # Issue 4991: reject unexpected exit-0 SHADER ERROR, Parse/Compile Error, Failed to load script and C++ ERROR lines;
  # exempt only documented headless/teardown notices and strictly check-scoped negative-test probes on main.
  tr -d '\r' < "$1" | awk -v check="${2:-}" '
    /^[[:space:]]*the next SHADER ERROR is planted[[:space:]]*$/ { planted_one = 1; next }
    /^[[:space:]]*The shader errors below are planted[[:space:]]*$/ { planted_tail = 1; next }
    /^[[:space:]]*(PASS|FAIL)([[:space:]:]|$)/ { planted_one = 0; planted_compile = 0; planted_tail = 0 }
    /SCRIPT ERROR/ { next }
    /^[[:space:]]*SHADER ERROR:/ { if (planted_tail) next; if (planted_one) { planted_one = 0; planted_compile = 1; next } n++; next }
    /^[[:space:]]*ERROR:[[:space:]]+Shader compilation failed/ { if (planted_tail) next; if (planted_compile) { planted_compile = 0; next } n++; next }
    /^[[:space:]]*(ERROR:[[:space:]]*)?(Parse|Compile) Error([[:space:]:]|$)/ || /res:\/\/.*(Parse|Compile) Error([[:space:]:]|$)/ { n++; next }
    /^[[:space:]]*ERROR:[[:space:]]+Failed to load script([[:space:]:"'\'']|$)/ { n++; next }
    /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+(placeholder hull:[[:space:]]+[^[:space:]]+[[:space:]]*$|Failed to read the root certificate store\.|The object does not have any '\''meta'\'' values with the key |Condition "!is_inside_tree\(\)" is true\. Returning: Transform3D\(\)|Condition "slot >= slot_max" is true\. Returning: nullptr|Parameter "t" is null\.|The process [0-9]+ does not exist or is not a child of the calling process\.|Error calling deferred method: '\''Window::Viewport::_drop_mouse_over'\'':)/ { next }
    /^[[:space:]]*(USER[[:space:]]+)?ERROR:.*(leaked at exit|were never freed|still in use at exit|ObjectDB instances (were )?leaked|RIDs? (allocations )?of type .* leaked)/ { next }
    check == "hybrid_surface_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+(LOOK: no micro-materials for |\[assets\] (micro-materials for .* could not be baked|.* is not a micro library)|Parse JSON failed\. Error at line [0-9]+:)/ { next }
    check == "campaign_host_prefetch_burn6_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+(Cannot open file|Unrecognized binary resource file:|Failed loading resource:|Error loading resource:|Error while loading file|No loader found for resource:)[[:space:]]*["'\'']?user:\/\/.*(broken_4614\.res|\.held)/ { next }
    check == "map3d_slice_burn6_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+(Cannot open file|Unrecognized binary resource file:|Failed loading resource:|Error loading resource:|Error while loading file|No loader found for resource:)[[:space:]]*["'\'']?res:\/\/render\/held_/ { next }
    check == "weapon_layer_atlas_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+PILOT\.draw: missing registry layer '\''sunward_heavy_hit\/sparks'\''/ { next }
    check == "faction_death_style_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+PILOT\.draw: missing registry layer '\''meridian_death\/nonexistent_layer'\''/ { next }
    check == "attach_check" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+ATTACH FAIL: ST_slab_broken / { next }
    check == "battle_recovery_2171_test" && /^[[:space:]]*(USER[[:space:]]+)?ERROR:[[:space:]]+NOT PORTED: 2171 check reason/ { next }
    /^[[:space:]]*(USER[[:space:]]+)?ERROR:/ { n++; next }
    END { print n + 0 }'
}
apply_budget() {
  plan_s=${1:-0}; plan_wall=$plan_s; need=$(( (plan_s * 115 + 99) / 100 )); [ "$need" -le 1080 ] || need=1080
  if [ "$need" -gt "$BUDGET" ]; then echo "  shard: WARN, $plan_s s planned for a $BUDGET s budget; budget raised to $need s. Update the branch's shard count."; BUDGET=$need
  elif [ $(( plan_s * 100 )) -gt $(( BUDGET * 80 )) ]; then echo "  shard: WARN, $plan_s s planned is over 80 percent of the $BUDGET s budget."; fi
}

run_check() {
  name=$1 script=$2 setup=$3 args=$4
  left=$(( deadline - $(date +%s) ))
  if [ "$left" -le 0 ]; then
    echo "  $name: FAIL (not run: the shard's $BUDGET s budget was used up)"
    return 1
  fi

  xdg="$T/xdg/$name"
  if ! mkdir "$xdg"; then echo "  $name: FAIL (could not create its user dir)"; return 1; fi
  fx="$T/fixtures/$name.json"
  set --
  case "$setup" in
    fixture:*)
      if ! timeout -k 10 "$left" node "$ROOT/contrib/opus/tools/${setup#fixture:}" "$fx" > "$T/logs/$name.fixture.log" 2>&1 < /dev/null; then
        echo "  $name: FAIL (fixtures: node contrib/opus/tools/${setup#fixture:})"
        tail -5 "$T/logs/$name.fixture.log" | sed 's/^/    /'
        return 1
      fi ;;
    userdir)
      # Onboarding accepts an explicit profile only at <Godot temp>/voidsworn-onboarding-*/profile.
      # Ask the engine instead of assuming /tmp. The profile still points to this check's own data.
      probe="$T/logs/$name.temp.log"
      [ "$left" -le 20 ] || left=20
      if ! run_godot "$left" "$G" --headless --path "$P" --script res://tools/ci/print_temp_dir.gd > "$probe" 2>&1 < /dev/null ||
        grep -q 'SCRIPT ERROR' "$probe"; then
        echo "  $name: FAIL (could not read Godot's temp dir)"
        failure_excerpt "$probe"
        return 1
      fi
      godot_temp=$(tr -d '\r' < "$probe" | sed -n 's/^GODOT_TEMP_DIR=//p')
      if ! profile=$(GODOT_TEMP_DIR="$godot_temp" CHECK_USER_DIR="$xdg" scratch onboarding); then
        echo "  $name: FAIL (could not create its onboarding profile alias)"
        return 1
      fi
      # Only remove the alias. The underlying profile stays with this shard when it fails.
      trap 'CHECK_PROFILE_ALIAS="$profile" scratch unlink-onboarding || exit 1' EXIT
      xdg="$profile"
      set -- "$profile" ;;
    -) ;;
    *) echo "  $name: FAIL (unknown setup $setup)"; return 1 ;;
  esac
  if [ "$args" != "-" ]; then
    # Split the list's space-separated words before substitution, keeping paths with spaces whole.
    set -f
    # shellcheck disable=SC2086
    for arg in $args; do
      case "$arg" in
        '{fixture}'*) arg="$fx${arg#'{fixture}'}" ;;
        '{repo}'*) arg="$ROOT${arg#'{repo}'}" ;;
      esac
      set -- "$@" "$arg"
    done
    set +f
  fi

  t0=$(date +%s)
  left=$(( deadline - t0 ))
  if [ "$left" -le 0 ]; then
    echo "  $name: FAIL (not run: the shard's $BUDGET s budget was used up during setup)"
    return 1
  fi
  lim=300; [ "$left" -lt "$lim" ] && lim=$left
  [ "$#" -eq 0 ] || set -- -- "$@"
  log="$T/logs/$name.log"
  run_godot "$lim" "$G" --headless --path "$P" --script "res://$script" "$@" > "$log" 2>&1 < /dev/null
  code=$?
  se=$(grep -c 'SCRIPT ERROR' "$log")
  ee=$(engine_errors "$log" "$name")
  s=$(( $(date +%s) - t0 ))
  if [ "$code" -eq 0 ] && [ "$se" -eq 0 ] && [ "$ee" -eq 0 ]; then
    skip_notice=$(tr -d '\r' < "$log" | sed -n '/^CI_CHECK_SKIPPED:/{p;q;}')
    if [ -n "$skip_notice" ]; then
      skip_reason=${skip_notice#CI_CHECK_SKIPPED:}
      skip_reason=${skip_reason# }
      if [ "${GITHUB_REF:-}" = refs/heads/main ]; then
        echo "  $name: FAIL (skipped on main, ${s} s): ${skip_reason:-no reason reported}"
        return 1
      fi
      echo "  $name: SKIPPED (${s} s): ${skip_reason:-no reason reported}"
    else
      echo "  $name: PASS (${s} s)"
      # Keep report-only findings visible in CI without counting them as skips.
      tr -d '\r' < "$log" | sed -n "s/^CI_CHECK_REPORT: /  $name: REPORT /p"
    fi
  else
    why="exit code $code"; [ "$code" -eq 124 ] && why="time limit ($lim s)"; [ "$code" -eq 137 ] && why="time limit ($lim s), had to be killed"; [ "$se" -gt 0 ] && why="$why, $se SCRIPT ERROR line(s)"; [ "$code" -eq 0 ] && [ "$ee" -gt 0 ] && why="$why, $ee ERROR/SHADER/PARSE line(s)"
    echo "  $name: FAIL ($why)"
    if [ "$code" -gt 128 ]; then
      echo '    crash tail (last 80 log lines):'
      tail -n 80 "$log" | sed 's/^/    /' > "$T/logs/$name.crash"
      cat "$T/logs/$name.crash"
    else
      failure_excerpt "$log"
    fi
    return 1
  fi
}

# Private entry point for xargs workers. Each writes a separate report so excerpts do not interleave.
if [ "${1:-}" = --worker ]; then
  shift
  name=$1
  # Finish worker cleanup before recording its result. xargs fails only if dispatch or recording fails.
  (run_check "$@") > "$T/logs/$name.report" 2>&1
  echo "$?" > "$T/logs/$name.status"
  exit $?
fi

cd "$(dirname "$0")/../.." || exit 1
P=$(pwd)            # godot/
ROOT=$(cd .. && pwd)
G="${GODOT:-godot}"
# Hosted shards must use the import for the tree picked by the trusted plan. Local runs need no receipt.
if [ -n "${GODOT_CI_TREE:-}" ]; then
  if [ ! -d "$P/.godot/imported" ] || [ ! -r "$RUNNER_TEMP/ci-godot-tree" ] ||
    [ "$(cat "$RUNNER_TEMP/ci-godot-tree")" != "$GODOT_CI_TREE" ]; then
    echo "FAIL: missing Godot import for the planned tree $GODOT_CI_TREE."
    exit 1
  fi
fi
BUDGET="${GODOT_CHECKS_BUDGET:-1080}"
case "$BUDGET" in ""|0*|*[!0-9]*) echo "FAIL: GODOT_CHECKS_BUDGET must be a positive whole number of seconds."; exit 2 ;; esac
JOBS="${GODOT_SHARD_JOBS:-3}"
case "$JOBS" in ""|0*|*[!0-9]*) echo "FAIL: GODOT_SHARD_JOBS must be a positive whole number."; exit 2 ;; esac
F=0
TIMES="${GODOT_CHECKS_TIMES:-$P/tools/ci/godot_check_times.txt}"
SHARD="${SHARD:-1/1}"
si=${SHARD%/*}; sn=${SHARD#*/}
case "$SHARD" in */*) ;; *) si=x ;; esac
case "$si" in ""|*[!0-9]*) si=x ;; esac
case "$sn" in ""|*[!0-9]*) si=x ;; esac
if [ "$si" = x ]; then echo "FAIL: SHARD must be i/n with whole numbers, got '$SHARD'."; exit 2; fi
if [ "$si" -lt 1 ] || [ "$si" -gt "$sn" ]; then echo "FAIL: SHARD $SHARD is outside 1/$sn to $sn/$sn."; exit 2; fi
if command -v cygpath > /dev/null 2>&1; then
  case "${RUNNER_TEMP:-}" in
    //*) ;;
    /*) RUNNER_TEMP=$(cygpath -m "$RUNNER_TEMP") || RUNNER_TEMP=
        export RUNNER_TEMP ;;
  esac
fi
if ! T=$(scratch shard); then
  echo "FAIL: could not prepare Godot check scratch space."; exit 1
fi
SCRATCH=${T%/godot_checks}
echo "  scratch: $SCRATCH"
trap 'code=$?; if [ "$code" -ne 0 ]; then
  echo "  scratch kept: $SCRATCH"
elif ! CHECK_SHARD_SCRATCH="$T" scratch remove-shard; then
  echo "WARN: could not clean all passing Godot check scratch space at $SCRATCH."
fi; exit "$code"' EXIT

# The full check list, the same on every shard. Exit 1 means the list printed but has problems: step 1 reports them.
LIST="$T/godot_checks.txt"
(cd "$ROOT" && node --preserve-symlinks-main tools/ci/godot_registry.js --list godot) > "$LIST" 2> "$T/list_problems.txt"
list_code=$?
if [ "$list_code" -gt 1 ] || ! grep -q '^headless|' "$LIST"; then
  cat "$T/list_problems.txt"
  echo "FAIL: could not make the Godot check list (tools/ci/godot_registry.js); no Godot check ran here."; exit 1
fi

# 0. the shard plan: same on every shard. Lines: shard|class|script|setup|args|reason, in list order.
# Issue 4360 + 4991: simulate JOBS workers in longest-first order for wall-clock makespan; scale Shard 1's 40 s base by JOBS.
grep '^headless|' "$LIST" | TIMES="$TIMES" awk -F'|' '
  BEGIN { tf = ENVIRON["TIMES"]; while ((getline l < tf) > 0) { if (l ~ /^#/ || l == "") continue; split(l, a, " "); t[a[1]] = a[2] + 0 } }
  { nm = $2; sub(/.*\//, "", nm); sub(/\.gd$/, "", nm); w = ($3 ~ /^step:/) ? 0 : ((nm in t) ? t[nm] : 10)
    printf "%d|%07d|%s|%s\n", w, NR, nm, $0 }' | sort -t'|' -k1,1nr -k3,3 -k2,2n | tee "$T/ranked.txt" | awk -F'|' -v n="$sn" -v jobs="$JOBS" '
  BEGIN { if (n > 1) pack[1] = 40 * jobs; for (k = 1; k <= n; k++) for (j = 1; j <= jobs; j++) wk[k, j] = 0 }
  { best = 1; for (k = 2; k <= n; k++) if (pack[k] < pack[best]) best = k
    if ($6 ~ /^step:/) best = 1
    pack[best] += $1
    if ($6 !~ /^step:/) { w = 1; for (j = 2; j <= jobs; j++) if (wk[best, j] < wk[best, w]) w = j; wk[best, w] += $1 }
    line = $0; sub(/^[^|]*\|[^|]*\|[^|]*\|/, "", line); printf "%s|%d|%s\n", $2, best, line }
  END { for (k = 1; k <= n; k++) { wall = 0; for (j = 1; j <= jobs; j++) if (wk[k, j] > wall) wall = wk[k, j]; printf "load|%d|%d\n", k, wall > "/dev/stderr" } }' 2> "$T/loads.txt" | sort -t'|' -k1,1n | cut -d'|' -f2- > "$T/plan.txt"
# The plan must hold every headless line of the list exactly once, each with a shard from 1 to n; otherwise stop (Artoo
# on PR 1615: a planner error could leave a short or empty plan and an empty shard would still say PASS).
# GODOT_CHECKS_PLAN_EDIT (tests only) is a sed script applied to the plan first, so godot_shard_tests.js can break it.
if [ -n "${GODOT_CHECKS_PLAN_EDIT:-}" ]; then sed -e "$GODOT_CHECKS_PLAN_EDIT" "$T/plan.txt" > "$T/plan_edit.txt"; mv "$T/plan_edit.txt" "$T/plan.txt"; fi
grep '^headless|' "$LIST" | sort > "$T/plan_want.txt"
cut -d'|' -f2- "$T/plan.txt" | sort > "$T/plan_got.txt"
badshard=$(awk -F'|' -v n="$sn" '$1 !~ /^[0-9]+$/ || $1 < 1 || $1 > n' "$T/plan.txt" | head -3)
if ! cmp -s "$T/plan_want.txt" "$T/plan_got.txt" || [ -n "$badshard" ] || [ ! -s "$T/plan_want.txt" ]; then
  echo "  shard: FAIL, the shard plan does not hold every headless line exactly once:"
  diff "$T/plan_want.txt" "$T/plan_got.txt" | head -8 | sed 's/^/    /'
  [ -n "$badshard" ] && echo "$badshard" | sed 's/^/    bad shard: /'
  echo "FAIL: the shard plan is broken, so this shard is a failed check (not a skip); no Godot check ran here."; exit 1
fi
mine=$(awk -F'|' -v i="$si" '$1 == i' "$T/plan.txt" | grep -vc '|step:')
est=$(awk -F'|' -v i="$si" '$2 == i {print $3}' "$T/loads.txt")
echo "  shard: $si of $sn, $mine checks, about $est s by the recorded times"
# A branch can still use an older shard count after CI merges in main's longer check list.
# Allow 15 percent wall-clock headroom above the JOBS-worker plan, capped at 1080 s.
[ $# -gt 0 ] || apply_budget "$est"
if [ "${GODOT_CHECKS_PLAN:-0}" = 1 ]; then cat "$T/plan.txt"; exit $?; fi

# 1. the list is whole (shard 1 only: the list and the plan are the same on every shard). The times file is checked too
# (issue 3138): two branches that both change a check's time union-merge into two lines for one name.
if [ "$si" -eq 1 ]; then
if [ "$list_code" -ne 0 ]; then
  cat "$T/list_problems.txt"
  F=$((F+1))
else
  echo "  list: PASS ($(grep -c '' "$LIST") test scripts: $(grep -c '^headless|' "$LIST") headless, $(grep -c '^gpu|' "$LIST") gpu, $(grep -c '^retired|' "$LIST") retired)"
fi
fi

# 2. the headless checks. Workers share the same deadline, including time spent in setup.
ran=0; skipped=0; t_all=$(date +%s)
awk -F'|' -v i="$si" '$1 == i' "$T/plan.txt" | cut -d'|' -f2- > "$T/headless.txt" || exit 1
while IFS='|' read -r cls script setup args reason; do
  name=${script##*/}; name=${name%.gd}
  if [ $# -gt 0 ]; then case " $* " in *" $name "*) ;; *) continue ;; esac; fi
  printf '%s|%s|%s|%s\n' "$name" "$script" "$setup" "$args" || exit 1
done < "$T/headless.txt" > "$T/selected.txt" || exit 1
# Start the longest checks first, so none is left running alone at the end of the shard. ranked.txt is the plan's own
# longest-first order. The report below still reads selected.txt, so a check lost here is a FAIL there.
awk -F'|' 'NR == FNR { rank[$3] = FNR; next } { print rank[$1] "|" $0 }' "$T/ranked.txt" "$T/selected.txt" |
  sort -t'|' -k1,1n | cut -d'|' -f2- > "$T/run_order.txt" || exit 1
[ $# -eq 0 ] || apply_budget "$(awk -F'|' -v jobs="$JOBS" 'BEGIN { for (j = 1; j <= jobs; j++) wk[j] = 0 } NR == FNR { wt[$3] = $1 + 0; next } $3 !~ /^step:/ { w = 1; for (j = 2; j <= jobs; j++) if (wk[j] < wk[w]) w = j; wk[w] += wt[$1] } END { m = 0; for (j = 1; j <= jobs; j++) if (wk[j] > m) m = wk[j]; print m }' "$T/ranked.txt" "$T/run_order.txt")"
# Keep 1.15 plan checks above, and give real execution at least 1.5x planned wall time (cap 1080 s) for slow runners.
headroom=$(( (${plan_wall:-0} * 150 + 99) / 100 )); [ "$headroom" -le 1080 ] || headroom=1080
if [ "$headroom" -gt "$BUDGET" ]; then BUDGET=$headroom; echo "  shard: execution deadline ${BUDGET} s (1.5x ${plan_wall} s plan, cap 1080 s)"; fi
deadline=$(( t_all + BUDGET ))
# Issue 4490: a crash in engine shutdown calls abort(), which loses any text the C library still buffers for a file.
# On Linux a pseudo terminal makes it write each line at once. Use it only where script proves it passes on exit codes.
PTY=0
if [ "$(uname -s)" = Linux ]; then
  SHELL=/bin/sh script -qec 'exit 7' /dev/null > /dev/null 2>&1 < /dev/null
  [ "$?" -ne 7 ] || PTY=1
fi
export P ROOT G T BUDGET deadline PTY
while IFS='|' read -r name script setup args; do
  case "$setup" in step:*) continue ;; esac
  printf '%s\000' "$name" "$script" "$setup" "$args"
done < "$T/run_order.txt" | xargs -0 -r -n 4 -P "$JOBS" sh "$P/tools/ci/run_checks.sh" --worker
if [ "$?" -ne 0 ]; then echo "  workers: FAIL (could not dispatch or record every check)"; F=$((F+1)); fi

while IFS='|' read -r name script setup args; do
  case "$setup" in step:*) echo "  $name: in its own step (${setup#step:})"; continue ;; esac
  [ ! -f "$T/logs/$name.log" ] || ran=$((ran+1))
  if [ -s "$T/logs/$name.status" ] && cat "$T/logs/$name.report"; then
    [ "$(cat "$T/logs/$name.status")" = 0 ] || F=$((F+1))
    if grep -q "^  $name: SKIPPED " "$T/logs/$name.report"; then skipped=$((skipped+1)); fi
    # Append from the parent in list order, since the workflow's summary filter omits backtrace lines.
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -f "$T/logs/$name.crash" ]; then
      {
        printf '\n#### %s crash tail\n\n' "$name"
        cat "$T/logs/$name.crash"
        printf '\n'
      } >> "$GITHUB_STEP_SUMMARY"
    fi
  else
    echo "  $name: FAIL (worker did not record a complete result)"
    F=$((F+1))
  fi
done < "$T/selected.txt" || exit 1
echo "Ran $ran headless Godot checks (shard $si of $sn) in $(( $(date +%s) - t_all )) s."
if [ $F -eq 0 ]; then echo "PASS: $((ran - skipped)) headless Godot checks passed; $skipped skipped."; else echo "FAIL: $F Godot check(s) failed."; exit 1; fi
