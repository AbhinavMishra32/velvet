#!/bin/zsh
# Builds the phone app so that it runs on this Mac, without Xcode: the real UIKit and SwiftUI of iOS, as Mac Catalyst. For looking at it, not for the phone.
set -e; cd "${0:A:h}"; python3 port.py; D=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; S=/Library/Developer/CommandLineTools/SDKs/MacOSX27.3.sdk; I=$S/System/iOSSupport; A=$D/build/VelvetMobile.app/Contents; mkdir -p $A/MacOS $A/Resources $D/modules
# only what changed is compiled again
O=$D/obj; mkdir -p $O; python3 - $O $PWD/Shared/*.swift $PWD/App/*.swift <<'M' > $O/map.json
import json,sys,os
o=sys.argv[1]; m={"":{"swift-dependencies":o+"/all.swiftdeps"}}
for f in sys.argv[2:]:
    n=o+"/"+f.split("/")[-2]+"-"+os.path.basename(f)[:-6]; m[f]={"object":n+".o","swift-dependencies":n+".swiftdeps"}
print(json.dumps(m))
M
# the engine: its libraries come from Engine/libs.sh, the rest is compiled here when it changed
W=$D/engine/preview; T=(-target arm64-apple-ios27.0-macabi -isysroot $S -iframework $I/System/Library/Frameworks); E=$PWD/Engine
[[ $W/remux.o -nt $E/remux.c ]] || clang $T -O2 -Wno-deprecated-declarations -I$W/include -c $E/remux.c -o $W/remux.o
[[ $W/curl.o -nt $E/curl.mm && $W/curl.o -nt $E/curl/curl.h ]] || clang++ $T -std=c++20 -fobjc-arc -O2 -I$E -c $E/curl.mm -o $W/curl.o
[[ $W/stream.o -nt ../Engine/stream.cpp && $W/stream.o -nt ../Engine/vault.hpp && $W/stream.o -nt ../Engine/stream.h && $W/stream.o -nt $E/curl/curl.h ]] || clang++ $T $(sed 's/-mmacosx-version-min=[0-9.]*//; s/-std=c++17//' ../Engine/flags) -std=c++20 -w -I$E -I$W/include -I../Engine/include -I/opt/homebrew/opt/boost/include -c ../Engine/stream.cpp -o $W/stream.o
LIBS=($W/stream.o $W/remux.o $W/curl.o $W/lib/{libtorrent-ac,libssl,libcrypto,libavformat,libavcodec,libswresample,libavutil}.a -lc++ -lz -framework SystemConfiguration -framework CoreFoundation -framework Security -Xlinker -dead_strip)
swiftc -Onone -import-objc-header $E/bridge.h -incremental -j6 -output-file-map $O/map.json -swift-version 5 -parse-as-library -module-name VelvetMobile -module-cache-path $D/modules -sdk $S -target arm64-apple-ios27.0-macabi -Fsystem $I/System/Library/Frameworks -I $I/usr/lib/swift -L $I/usr/lib/swift $PWD/Shared/*.swift $PWD/App/*.swift $LIBS -o $A/MacOS/VelvetMobile
cat > $A/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.velvet.mobile.preview</string><key>CFBundleName</key><string>Velvet Mobile</string><key>CFBundleExecutable</key><string>VelvetMobile</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>0.1</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>27.0</string><key>UIDeviceFamily</key><array><integer>2</integer></array><key>UILaunchScreen</key><dict/><key>UIApplicationSupportsIndirectInputEvents</key><true/><key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict><key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict><key>UIUserInterfaceStyle</key><string>Dark</string></dict></plist>
P
[ -d $A/Resources/depth.mlmodelc ] || cp -R $PWD/Phone/depth.mlmodelc $A/Resources/; cp Phone/logo-*.png $A/Resources/; codesign --force -s - $A/.. 2>/dev/null; echo "built ${A:h}"
