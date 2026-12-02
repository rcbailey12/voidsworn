#!/usr/bin/env bash
# Issue 2436: render layered-weapon bench rows as labelled mp4 clips on the cloud software renderer (Forward+ on lavapipe).
# Based on contrib/opus/experiments/layer_split_fx/tools/clip.sh (issue 2419). Renders are serialized with flock
# /tmp/ls_render.lock: two Godot instances at once can run the 16 GB container out of memory.
# usage: wclip.sh <godot project dir> <row[,row...]> <camera 170|26> <layers: "" today, "all", or a comma list> <out dir> [label] [WxH]
# rows come from godot/bench/look_moments_layer_weapons.json (_wide rows are meant for camera 170, the rest for 26).
# WxH defaults to 960x540; 640x360 renders about twice as fast for iteration.
# Writes <out>/<row>__c<cam>__<tag>.mp4 plus a contact sheet .jpg (every 6th frame, up to 16). tag = layers or "today".
set -euo pipefail
PROJ="$1"; ROW="$2"; CAM="$3"; LAYERS="$4"; OUT="$5"; LABEL="${6:-}"; SIZE="${7:-960x540}"
TAG="${LAYERS:-today}"; TAG="${TAG//,/+}"
W="${SIZE%x*}"; H="${SIZE#*x}"
mkdir -p "$OUT"
WORK="$(mktemp -d /tmp/lwclip.XXXXXX)"
MJ="$WORK/moments.json"
python3 - "$PROJ/bench/look_moments_layer_weapons.json" "$CAM" "$MJ" "$W" "$H" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); d["cameras"]=[int(sys.argv[2])]
w,h=int(sys.argv[4]),int(sys.argv[5]); d["cell"]=[w,h]; d["crop"]={str(c):[w,h] for c in (170,26)}
json.dump(d,open(sys.argv[3],"w"))
PY
cp "$MJ" "$PROJ/bench/_lw_tmp_$$.json"
export VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json
export VS_LAYER_SPLIT="${LAYERS:-off}"   # Artoo on PR 2461: an explicit off, never empty (empty falls back to the project setting)
set +e
flock /tmp/ls_render.lock timeout 6600 xvfb-run -a -s "-screen 0 1280x720x24" godot --audio-driver Dummy --path "$PROJ" --rendering-driver vulkan --rendering-method forward_plus \
  --fixed-fps 60 --disable-vsync --windowed --resolution "$SIZE" res://bench/look_bench.tscn -- \
  --out "$WORK/run" --part moments --moments "res://bench/_lw_tmp_$$.json" --only "$ROW" --size "$SIZE" --no-warm --env-quality high --grid 30 \
  > "$WORK/log.txt" 2>&1
RC=$?
set -e
rm -f "$PROJ/bench/_lw_tmp_$$.json" "$PROJ/bench/_lw_tmp_$$.json.import"
FAIL=0
for R in ${ROW//,/ }; do
FR="$WORK/run/moments/${R}__c${CAM}"
# Artoo and Codex on PR 2461: one frame is not a clip. The render must exit 0, print LOOK_BENCH_DONE, and leave as many
# frames as the row's windows ask for (the sum of each window's frame count).
WANT=$(python3 -c "import json,sys;d=json.load(open(sys.argv[1]));r=[x for x in d['rows'] if x['id']==sys.argv[2]];print(sum(int(w[2]) for w in r[0]['windows']) if r else 0)" "$MJ" "$R" 2>/dev/null || echo 0)
GOT=$(ls "$FR"/f*.png 2>/dev/null | wc -l)
# Codex on PR 2461: a script or parse error fails the clip too, before anything is encoded.
SCRIPT_ERR=0
if grep -qE "SCRIPT ERROR|Parse Error" "$WORK/log.txt"; then SCRIPT_ERR=1; fi
if [ "$RC" != 0 ] || [ "$SCRIPT_ERR" = 1 ] || ! grep -q "LOOK_BENCH_DONE" "$WORK/log.txt" || [ "$WANT" = 0 ] || [ "$GOT" -lt "$WANT" ]; then
  echo "CLIP FAILED $R rc=$RC script_errors=$SCRIPT_ERR frames=$GOT of $WANT (log kept at $WORK/log.txt)"; grep -E "ERROR|SCRIPT ERROR|Parse Error|LOOK_BENCH" "$WORK/log.txt" | head -20; FAIL=1; continue
fi
NAME="${R}__c${CAM}__${TAG}${LABEL:+_$LABEL}"
TXT="$R  cam $CAM  layers $TAG ${LABEL}"
TXT="${TXT//:/\\:}"
ffmpeg -loglevel error -y -framerate 30 -i "$FR/f%03d.png" -vf "pad=ceil(iw/2)*2:ceil(ih/2)*2,drawtext=text='$TXT':x=10:y=10:fontsize=16:fontcolor=white:box=1:boxcolor=black@0.6" \
  -c:v libx264 -pix_fmt yuv420p -crf 20 "$OUT/$NAME.mp4"
python3 - "$FR" "$OUT/$NAME.jpg" "$TXT" <<'PY'
import sys,glob
from PIL import Image,ImageDraw
fs=sorted(glob.glob(sys.argv[1]+"/f*.png")); fs=fs[::max(1,len(fs)//16 or 1)][:16]
ims=[Image.open(f).convert("RGB") for f in fs]
w,h=480,int(480*ims[0].height/ims[0].width)
ims=[im.resize((w,h)) for im in ims]
cols=4; rows=(len(ims)+cols-1)//cols
sh=Image.new("RGB",(cols*w,rows*h+24),(0,0,0))
for i,im in enumerate(ims): sh.paste(im,((i%cols)*w,(i//cols)*h+24))
ImageDraw.Draw(sh).text((6,4),sys.argv[3].replace("\\:",":")+"  (%d frames at 30 fps, every %dth shown)"%(len(glob.glob(sys.argv[1]+"/f*.png")),max(1,len(glob.glob(sys.argv[1]+"/f*.png"))//16)),fill=(255,255,255))
sh.save(sys.argv[2],quality=85)
PY
echo "CLIP OK $OUT/$NAME.mp4 frames=$(ls "$FR" | wc -l) rc=$RC"
done
grep -E "impact at|LOOK_BENCH" "$WORK/log.txt" | head -5 || true
[ "$FAIL" = 0 ] && rm -rf "$WORK"
exit $FAIL
