#!/bin/zsh
# shoot.sh name KEY=value … : one picture of the preview. It closes itself.
N=$1; shift; R=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; D=$R/shots; mkdir -p $D; rm -f $D/$N.png
env "$@" SNAP=$D/$N $R/build/VelvetMobile.app/Contents/MacOS/VelvetMobile > $D/$N.log 2>&1 & P=$!
for i in {1..60}; do sleep 0.5; kill -0 $P 2>/dev/null || break; done; kill $P 2>/dev/null; [ -f $D/$N.png ] && echo "$N ok" || { echo "$N failed"; tail -4 $D/$N.log | cut -c1-300; }
