#!/bin/bash
# job.sh <arm> <faction> <ai> <pairseed> <count>
arm=$1; f=$2; ai=$3; ps=$4; n=$5
dir=/home/user/ctl; [ "$arm" = treatment ] && dir=/home/user/trt
out=/home/user/simrun/logs/${arm}_${f}_${ai}_${ps}.log
grep -q '^RUNS_COMPLETE' "$out" 2>/dev/null && exit 0
cd $dir && PFACTION=$f AI=$ai PAIRSEED=$ps SIM_ARM=$arm godot --headless --path godot --script res://rules/sim/balance_sim.gd -- run $n > $out.tmp 2>&1 && mv $out.tmp $out
