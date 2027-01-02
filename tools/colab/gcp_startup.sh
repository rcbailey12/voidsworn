#!/bin/bash
# R604: the whole life of one Spot VM. It bakes its ships, copies each one to the bucket as it lands and deletes itself.
set -euo pipefail; shopt -s nullglob
finish() {
  echo "vs-bake ends with code $?"; trap - EXIT; set +eu
  [ -d "$OUT" ] && copy_out; [ -d "$QUARANTINE" ] && gcloud storage rsync -r "$QUARANTINE" "$DEST/_quarantine"; gcloud storage cp "$LOG" "$DEST/vs-bake.log"
  # Never stop the VM instead. A stopped VM bills its disk for ever, a running one is deleted at the 3 hour limit.
  until NAME=$(meta name); ZONE=$(basename "$(meta zone)"); gcloud compute instances delete "$NAME" --zone="$ZONE" --quiet
  do sleep 30; done
}
trap finish EXIT
meta() { curl -fsS --retry 5 -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/$1"; }
copy_out() { gcloud storage rsync -r -x '.*\.tmp(/.*)?$' "$OUT" "$DEST/out"; }  # half-written files end in .tmp
optix() {  # each ship's bake and three renders ran on OptiX from start to end. The runner itself would also take CUDA
  for ship; do
    [ "$(grep -l 'Cycles device: OPTIX (' "$ship"log_{bake,render,render_concept,render_far}.txt | wc -l)" = 4 ] || return 1
    ! grep -H 'Cycles device: ' "$ship"log_*.txt | grep -v 'Cycles device: OPTIX (' >&2 || return 1  # the log names the step
  done
}
LOG=/var/log/vs-bake.log; exec > >(tee -a "$LOG") 2>&1; export HOME=/root DEBIAN_FRONTEND=noninteractive PATH="$PATH:/snap/bin"
RUN=$(meta attributes/run); PART=$(meta attributes/part); PIN=$(meta attributes/pin); SHIPS=$(meta attributes/ships); BUCKET=$(meta attributes/bucket)
DEST=$BUCKET/$RUN/$PART OUT=/content/drive/MyDrive/voidsworn_bakes/$RUN-$PART QUARANTINE=/content/_quarantine  # the runner accepts only this parent
export BLENDER=/content/blender/blender VOIDSWORN_REPO=/content/voidsworn PY=/content/venv/bin/python
mkdir -p "$OUT" /content/inputs /content/blender; gcloud storage rsync -r "$BUCKET/$RUN/inputs" /content/inputs
if gcloud storage ls "$DEST/out/" > /dev/null; then gcloud storage rsync -r "$DEST/out" "$OUT"; fi
LIBS="python3-venv libxi6 libxxf86vm1 libxfixes3 libxrender1 libgl1 libxkbcommon0 libsm6 libice6"
for _ in {1..20}; do apt-get update -qq && apt-get install -y -qq $LIBS && break; sleep 15; done  # first boot holds the lock
curl -fsSL --retry 5 --retry-all-errors -o /content/blender.tar.xz https://download.blender.org/release/Blender4.5/blender-4.5.14-linux-x64.tar.xz
echo "9ba871ff2ecd36526b77432745980b7e6664ecd0c7ca11c48849073dcfe06da3  /content/blender.tar.xz" | sha256sum --check -
tar -xJf /content/blender.tar.xz -C /content/blender --strip-components=1; git init -q "$VOIDSWORN_REPO"; cd "$VOIDSWORN_REPO"
git fetch -q --depth=1 --no-tags https://github.com/rcbailey12/voidsworn.git "$PIN"; git checkout -q --detach "$PIN"
/usr/bin/python3 -m venv /content/venv; "$PY" -c 'import sys; assert sys.version_info >= (3, 11)'; "$PY" -m pip install -q numpy==2.5.5 Pillow==13.0.0 scipy==1.17.1
BPY=/content/blender/4.5/python/bin/python3.11; "$BPY" -m ensurepip; "$BPY" -m pip install -q Pillow==13.0.0 scipy==1.17.1
"$BLENDER" -b --factory-startup --python-exit-code 1 --python-expr "import bpy, sys; sys.path.insert(0, 'tools/blender/r209')
from cycles_devices import configure_cycles_device as probe; sys.exit(0 if probe(bpy.context.scene) == 'OPTIX' else 1)"  # the PC bakes on OptiX, so a VM that starts without it stops here
# A restored ship that misses either gate is quarantined for inspection and baked again.
for ship in "$OUT"/*/; do
  if ! optix "$ship" || ! "$PY" -B tools/recipe/surface_gate.py --strict "$ship"*.glb > /dev/null; then
    mkdir -p "$QUARANTINE"
    ship_clean="${ship%/}"
    dst="$QUARANTINE/$(basename "$ship_clean")-$(date -u +%Y%m%dT%H%M%SZ)"
    echo "QUARANTINE: moving failed restored ship $ship_clean to $dst" >&2
    mv "$ship_clean" "$dst"
  fi
done
"$PY" -B -u tools/colab/colab_bake_runner.py --pin "$PIN" --ships "${SHIPS//./,}" --strict --purpose review --inputs /content/inputs --out-dir "$OUT" &
while [ -n "$(jobs -r)" ] && optix "$OUT"/*/; do copy_out || true; sleep 60; done  # the first ship off OptiX ends the run
if optix "$OUT"/*/; then wait $!; fi; copy_out
# The report stays outside the run folder, because --verify rejects files it does not know.
if "$PY" -B tools/recipe/surface_gate.py --strict "$OUT"/*/*.glb > /content/surface.json && optix "$OUT"/*/; then echo PASS; else echo FAIL; fi > /content/DONE
gcloud storage cp /content/surface.json "$DEST/surface.json"; gcloud storage cp /content/DONE "$DEST/DONE"
