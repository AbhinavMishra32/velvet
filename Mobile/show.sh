#!/bin/zsh
# Opens the newest preview in the size of an iPhone 15 and closes the one it opened before. SIZE=1180x820 for an iPad.
R=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; B=$R/build/VelvetMobile.app/Contents/MacOS/VelvetMobile; F=$R/preview.pid
[ -f $F ] && P=$(<$F) && [[ "$(ps -o comm= -p $P 2>/dev/null)" == $B ]] && kill $P && sleep 0.5
SIZE=${SIZE:-393x852} nohup $B > $R/preview.log 2>&1 < /dev/null & echo $! > $F; disown; sleep 3; kill -0 $(<$F) && echo "open ($(<$F))"
