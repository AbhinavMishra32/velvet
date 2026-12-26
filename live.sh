#!/bin/zsh
# Opens Velvet and lets every saved change appear in it while it runs, a film included. No Xcode.
# Only what changed is compiled and handed to the running app. When a change can't be taken over that way, the app is built and opened again.
#   ./live.sh        until Ctrl-C (the app stays open)
zmodload zsh/datetime; set -u; renice -n 12 $$ >/dev/null;   # the Mac belongs to whoever is watching a film
 cd "${0:A:h}"; R=$PWD; W=$R/build/live; A=/Applications/Velvet.app; IN=~/Library/Caches/local.atmoscinema.live; mkdir -p $W/host $W/part $W/src $W/Engine $IN
BASE=(-module-name AtmosCinema -swift-version 5 -target arm64-apple-macos26.0 -import-objc-header Engine/stream.h -D LIVE -D TESTS -enable-testing -Xfrontend -enable-implicit-dynamic -Xfrontend -enable-experimental-opaque-type-erasure -no-whole-module-optimization -incremental -j 4)
LIBS=($R/build/obj/stream.o $R/Engine/lib/libtorrent-ac.a $R/Engine/lib/libssl.a $R/Engine/lib/libcrypto.a -lc++ -lcurl -lz -framework SystemConfiguration -framework CoreFoundation -framework Security)
copy() { rsync -a --checksum --delete Sources/ $W/src/; cp Engine/stream.h $W/Engine/ }
map() { (cd $W; python3 -c 'import sys,json,glob
d=sys.argv[1]; o={"":{"swift-dependencies":d+"/all.swiftdeps"}}
for f in sorted(glob.glob("src/*.swift")): n=f[4:-6]; o[f]={"object":f"{d}/{n}.o","swift-dependencies":f"{d}/{n}.swiftdeps"}
json.dump(o,open(d+".json","w"))' $1) }
part() { map part; (cd $W; swiftc -Onone $BASE -output-file-map part.json -c src/*.swift 2>&1 | grep -E "error:" -A2 | cut -c1-240); return ${pipestatus[1]:-0} }
app() {   # the whole app, with every name kept so that single functions can be exchanged
    B=$EPOCHREALTIME; copy; map host; rm -f $W/Velvet; (cd $W; swiftc -O $BASE -output-file-map host.json src/*.swift $LIBS -Xlinker -export_dynamic -Xlinker -rename_section -Xlinker __TEXT -Xlinker __const -Xlinker __DATA -Xlinker __const -o Velvet 2>&1 | grep -E "error:" -A2 | cut -c1-240); [ -x $W/Velvet ] || return 1; [ -n "${1:-}" ] && printf "built in %.0f s\n" $((EPOCHREALTIME - B))
    if [ -f $W/hold ]; then rm -f $W/go; while [ ! -f $W/go ] && [[ $(seen) == ${LAST:-$(seen)} ]]; do sleep 0.3; done; [ -f $W/go ] || { echo "changed again before it was opened"; return 2; }; fi   # with a file called hold, a new build waits to be tried first, and a file called go opens it
    for X in $(pgrep -f "^$A/Contents/MacOS/Velvet"); do osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier($X).terminate" >/dev/null; for i in {1..40}; do kill -0 $X 2>/dev/null || break; sleep 0.25; done; done
    rm -f $IN/*.(dylib|said)(N); N=0; cp $W/Velvet $A/Contents/MacOS/Velvet; cp -R Resources/* $A/Contents/Resources/; codesign --force -s - $A/Contents/MacOS/Velvet 2>/dev/null; codesign --force -s - $A 2>/dev/null; [ -n "${QUIET:-}" ] || open $A; printf "opened after %.0f s\n" $((EPOCHREALTIME - B))
    part >/dev/null; touch $W/since; echo "open, waiting for changes" }
seen() { stat -f "%m %z %N" Sources/*.swift | md5 }
app || { echo "not opened: it doesn't compile"; exit 1; }; LAST=$(seen)
while sleep 0.25; do NOW=$(seen); [[ $NOW == $LAST ]] && continue; while sleep 0.3; do LAST=$(seen); [[ $LAST == $NOW ]] && break; NOW=$LAST; done   # several files saved in a row are one change
    T=$EPOCHREALTIME; copy; if [ -f $W/anew ]; then rm $W/anew; echo "building anew (asked to)"; app again; continue; fi; E=$(part); if [[ $E == *error:* ]]; then echo "not taken over:\n$E"; continue; fi
    O=($W/part/*.o(Nom)); O=(${(f)"$(find $W/part -name '*.o' -newer $W/since)"}); [[ -z $O ]] && continue; N=$((N + 1)); swiftc -emit-library -target arm64-apple-macos26.0 $O -Xlinker -undefined -Xlinker dynamic_lookup -o $W/$N.dylib 2>&1 | grep -E "error" ; codesign --force -s - $W/$N.dylib 2>/dev/null; mv $W/$N.dylib $IN/$N.dylib || continue
    for i in {1..40}; do [ -f $IN/$N.said ] && break; sleep 0.05; done; S=$(cat $IN/$N.said 2>/dev/null || echo "no answer"); if [[ $S == in ]]; then printf "changed in %.1f s: %s\n" $((EPOCHREALTIME - T)) "${(j:, :)${O:t:r}}"; else echo "building anew ($S)"; app again; fi; done
