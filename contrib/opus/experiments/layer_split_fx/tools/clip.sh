#!/usr/bin/env bash
# Issue 2419: render one layer-split bench row as a labelled mp4 on the cloud software renderer (Forward+ on lavapipe).
# Renders are serialized with flock /tmp/ls_render.lock: two Godot instances at once can run the 16 GB container out of memory.
# usage: clip.sh <godot project dir> <row id[,row id...]> <camera 170|26> <layers: "" for today, "all", or "flash,core"> <out dir> [label]
# Writes <out dir>/<row>__c<cam>__<tag>.mp4 plus a contact sheet <...>.jpg (every 8th frame), tag = layers or "today".
# Several rows in one call share the scene setup (about 4 minutes), so batch them.
set -euo pipefail
PROJ="$1"; ROW="$2"; CAM="$3"; LAYERS="$4"; OUT="$5"; LABEL="${6:-}"
TAG="${LAYERS:-today}"; TAG="${TAG//,/+}"
mkdir -p "$OUT"
WORK="$(mktemp -d /tmp/lsclip.XXXXXX)"
MJ="$WORK/moments.json"
python3 - "$PROJ/bench/look_moments_layer_split.json" "$CAM" "$MJ" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); d["cameras"]=[int(sys.argv[2])]
json.dump(d,open(sys.argv[3],"w"))
PY
cp "$MJ" "$PROJ/bench/_ls_tmp_$$.json"
export VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json
export VS_LAYER_SPLIT="$LAYERS"
set +e
flock /tmp/ls_render.lock timeout 1500 xvfb-run -a -s "-screen 0 1280x720x24" godot --audio-driver Dummy --path "$PROJ" --rendering-driver vulkan --rendering-method forward_plus \
  --fixed-fps 60 --disable-vsync --windowed --resolution 960x540 res://bench/look_bench.tscn -- \
  --out "$WORK/run" --part moments --moments "res://bench/_ls_tmp_$$.json" --only "$ROW" --size 960x540 --no-warm --env-quality high --grid 30 \
  > "$WORK/log.txt" 2>&1
RC=$?
set -e
rm -f "$PROJ/bench/_ls_tmp_$$.json" "$PROJ/bench/_ls_tmp_$$.json.import"
FAIL=0
for R in ${ROW//,/ }; do
FR="$WORK/run/moments/${R}__c${CAM}"
if [ ! -f "$FR/f000.png" ]; then
  echo "CLIP FAILED rc=$RC (log $WORK/log.txt)"; grep -E "ERROR|SCRIPT ERROR|Parse Error|LOOK_BENCH" "$WORK/log.txt" | head -20; FAIL=1; continue
fi
grep -E "SCRIPT ERROR|Parse Error" "$WORK/log.txt" | sort | uniq -c | head -10 || true
NAME="${R}__c${CAM}__${TAG}"
TXT="$R cam $CAM layers $TAG ${LABEL}"
TXT="${TXT//:/\\:}"
ffmpeg -loglevel error -y -framerate 30 -i "$FR/f%03d.png" -vf "pad=ceil(iw/2)*2:ceil(ih/2)*2,drawtext=text='$TXT':x=10:y=10:fontsize=18:fontcolor=white:box=1:boxcolor=black@0.6" \
  -c:v libx264 -pix_fmt yuv420p -crf 20 "$OUT/$NAME.mp4"
python3 - "$FR" "$OUT/$NAME.jpg" "$TXT" <<'PY'
import sys,glob
from PIL import Image,ImageDraw
fs=sorted(glob.glob(sys.argv[1]+"/f*.png"))[::8][:12]
ims=[Image.open(f).convert("RGB").crop((0,0,960,540)).resize((480,270)) for f in fs]
cols=4; rows=(len(ims)+cols-1)//cols
sh=Image.new("RGB",(cols*480,rows*270+24),(0,0,0))
for i,im in enumerate(ims): sh.paste(im,((i%cols)*480,(i//cols)*270+24))
ImageDraw.Draw(sh).text((6,4),sys.argv[3].replace("\\:",":")+"  (every 8th frame at 30 fps)",fill=(255,255,255))
sh.save(sys.argv[2],quality=85)
PY
echo "CLIP OK $OUT/$NAME.mp4 frames=$(ls "$FR" | wc -l) rc=$RC"
done
rm -rf "$WORK"
exit $FAIL
