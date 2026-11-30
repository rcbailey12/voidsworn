#!/usr/bin/env bash
# Issue 2419: the combined pass. The 20-ship fixed-clock fight (bench/scene_gate.tscn --still --film), cloud stand-in,
# filmed at one camera radius, with the layers off (today) or on. Writes <out>/battle__r<R>__<tag>.mp4 and a contact sheet.
# usage: battle.sh <godot project dir> <film radius 170|26> <layers: "" or "all"> <out dir> [--follow]
set -euo pipefail
PROJ="$1"; R="$2"; LAYERS="$3"; OUT="$4"; FOLLOW="${5:-}"
TAG="${LAYERS:-today}"; TAG="${TAG//,/+}"
mkdir -p "$OUT"; WORK="$(mktemp -d /tmp/lsbattle.XXXXXX)"
export VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json VS_LAYER_SPLIT="$LAYERS"
EXTRA=""; [ "$FOLLOW" = "--follow" ] && EXTRA="--follow_hits"
set +e
flock /tmp/ls_render.lock timeout 5400 xvfb-run -a -s "-screen 0 1280x720x24" godot --audio-driver Dummy --path "$PROJ" \
  --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1280x720 \
  res://bench/scene_gate.tscn -- --out "$WORK" --still --film 2 --film_r "$R" --env-quality high $EXTRA > "$WORK/log.txt" 2>&1
RC=$?
set -e
N=$(ls "$WORK"/film_*.jpg 2>/dev/null | wc -l)
if [ "$N" -eq 0 ]; then echo "BATTLE FAILED rc=$RC log $WORK/log.txt"; grep -E "SCRIPT ERROR|ERROR" "$WORK/log.txt" | head; exit 1; fi
NAME="battle__r${R}__${TAG}${FOLLOW:+_follow}"
ffmpeg -loglevel error -y -framerate 30 -pattern_type glob -i "$WORK/film_*.jpg" -vf "drawtext=text='20-ship fight  cam $R  layers $TAG':x=10:y=10:fontsize=20:fontcolor=white:box=1:boxcolor=black@0.6" -c:v libx264 -pix_fmt yuv420p -crf 22 "$OUT/$NAME.mp4"
python3 - "$WORK" "$OUT/$NAME.jpg" <<'PY'
import sys,glob
from PIL import Image
fs=sorted(glob.glob(sys.argv[1]+"/film_*.jpg")); fs=fs[len(fs)//3::max(1,(len(fs)*2//3)//12)][:12]
ims=[Image.open(f).convert("RGB").resize((480,270)) for f in fs]
sh=Image.new("RGB",(4*480,3*270))
for i,im in enumerate(ims): sh.paste(im,((i%4)*480,(i//4)*270))
sh.save(sys.argv[2],quality=85)
PY
echo "BATTLE OK $OUT/$NAME.mp4 frames=$N rc=$RC"; rm -rf "$WORK"
