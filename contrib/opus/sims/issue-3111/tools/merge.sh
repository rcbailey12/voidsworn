#!/bin/bash
# merge.sh: join part logs per arm into one log with a single RUNS_COMPLETE marker
cd /home/user/simrun
for arm in control treatment; do
  out=$arm.log; : > $out; total=0
  for f in logs/${arm}_*.log; do
    c=$(grep '^RUNS_COMPLETE' $f | awk '{print $2}'); [ -z "$c" ] && { echo "missing marker $f"; exit 1; }
    grep '^RUN ' $f >> $out; total=$((total+c))
  done
  echo "RUNS_COMPLETE $total" >> $out; echo "$arm $total"
done
