#!/bin/sh
# Issue 3953: the same proof views of one ship's BAKED blend, before or after (shots.py). Ryan's four spots: S9O spire caps
# (spires), S8 Sear bustle (bustle), V18 deck slits (deck), S11 flank louvre bed (flank); plus each ship's wide views.
# usage: render_set.sh BAKEROOT OUT TAG SHIP [SHIP ...]   ($BLENDER: blender.exe). BAKEROOT/<ship>/<cell>.blend from bake_only.sh.
set -u
ROOT=$1; OUT=$2; TAG=$3; shift 3
HERE=$(cd "$(dirname "$0")" && pwd)
B=${BLENDER:?set BLENDER}; [ "${CPU:-0}" = 1 ] && export CUDA_VISIBLE_DEVICES=-1
for SHIP in "$@"; do
  case $SHIP in
    voidsworn_S9O) V="battle;q34;spires=@R1_,R2_,R3_:0.1,1,0.3:1.15;spirecap=@R2_:0.35,0.75,0.55:0.75;coolers=@K2p_,K3p_:0,0.5,0.86:1.6;capside=@R1_,R2_,R3_:0,1,0.06:1.1;cap1=@R1_body_sun_tip:0,1,0.05:2.6;cap2=@R2_body_sun_tip:0,1,0.05:2.0;cap3=@R3_body_sun_tip:0,1,0.05:2.6;cap1q=@R1_body_sun_tip:0.45,0.75,0.5:2.6;cap3q=@R3_body_sun_tip:0.45,0.75,0.5:2.6" ;;
    voidsworn_S8) V="battle;q34;bustle=@T1_:-0.35,0.55,0.75:1.25;spires=@R3_,R4_,R5_:0.3,0.8,0.5:0.9;vent=@V2p_:0,0.7,0.7:1.5" ;;
    voidsworn_V18) V="battle;q34;deck=@DTP_,DTS_,CMDP_,CMDS_:0.0,0.55,0.83:1.4;slit=@CMDP_:0,0.6,0.8:2.2;stack=@RAD_:0.3,0.8,0.5:1.1;stackbattle=@RAD_:0,0.83,0.56:1.4;stackside=@RAD_:0,1,0.12:1.4" ;;
    voidsworn_S11) V="battle;q34;flank=@M1p_,G1_:0.0,0.55,0.83:1.3;mag=@M1p_:0,0.55,0.83:1.4;spire=@R2_:0.35,0.75,0.55:0.9;bustle=@G1_:-0.35,0.55,0.75:1.25" ;;
    voidsworn_V17) V="battle;q34;spires=@RAD:0.25,0.85,0.45:1.1;spirecap=@RAD3_:0.35,0.75,0.55:0.8" ;;
    voidsworn_S10) V="battle;q34;spires=@R1_,R2_,R3_:0.3,0.8,0.5:1.0;vent=@V1p_:0,0.7,0.7:1.5;cheek=@C1p_:0.2,0.7,0.6:1.6" ;;
    voidsworn_SB4) V="battle;q34;vent=@V1p_:0,0.7,0.7:1.6" ;;
    voidsworn_SF3) V="battle;q34;spire=@R1_:0.3,0.8,0.5:1.4;vent=@V1p_:0,0.7,0.7:1.6" ;;
    *) echo "no views for $SHIP"; continue ;;
  esac
  BL=$(ls "$ROOT/$SHIP"/*.blend | grep -v "_E_bake" | head -1)
  "$B" -b "$(cygpath -w "$BL")" -P "$(cygpath -w "$HERE/shots.py")" -- "$(cygpath -w "$OUT")" "${SHIP#voidsworn_}_$TAG" "$V" 720 32 2>&1 | grep -E "SHOT|NO OBJ|Error"
done
