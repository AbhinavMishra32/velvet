#!/bin/zsh
# Builds build/Velvet.app without Xcode. Fails if the app would need anything outside itself or macOS.
# The identifier and the folder in Application Support keep the old name, so that settings, history and sources stay where they are.
set -e; cd "${0:A:h}"; APP=${OUT:-build/Velvet.app}; A=$APP/Contents; mkdir -p "$A/MacOS" "$A/Resources" "$A/Helpers" build/obj
[[ build/obj/stream.o -nt Engine/stream.cpp && build/obj/stream.o -nt Engine/stream.h && build/obj/stream.o -nt Engine/vault.hpp ]] || clang++ $(cat Engine/flags) -std=c++20 -w -IEngine/include -I/opt/homebrew/opt/boost/include -I/opt/homebrew/opt/openssl@4/include -c Engine/stream.cpp -o build/obj/stream.o
swiftc -O -module-name AtmosCinema -swift-version 5 -target arm64-apple-macos26.0 -import-objc-header Engine/stream.h Sources/*.swift build/obj/stream.o Engine/lib/libtorrent-ac.a Engine/lib/libssl.a Engine/lib/libcrypto.a -lc++ -lcurl -lz -framework SystemConfiguration -framework CoreFoundation -framework Security -Xlinker -dead_strip -o "$A/MacOS/Velvet"
[ -n "$KEEP" ] || strip -x "$A/MacOS/Velvet"; cp -R Resources/* "$A/Resources/"; cp Engine/bin/ffmpeg Engine/bin/ffprobe "$A/Helpers/"
cat > "$A/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Velvet</string><key>CFBundleIconFile</key><string>Velvet</string><key>CFBundleIconName</key><string>Velvet</string><key>CFBundleIdentifier</key><string>local.atmoscinema</string><key>CFBundleName</key><string>Velvet</string><key>CFBundleDisplayName</key><string>Velvet</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>LSMinimumSystemVersion</key><string>26.0</string><key>NSHighResolutionCapable</key><true/><key>LSApplicationCategoryType</key><string>public.app-category.video</string><key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict></dict></plist>
P
for b in "$A/MacOS/Velvet" "$A/Helpers/ffmpeg" "$A/Helpers/ffprobe"; do if otool -L "$b" | tail -n +2 | grep -vE '^\s+(/usr/lib|/System)/'; then echo "error: $b needs something outside the app"; exit 1; fi; codesign --force -s - "$b" 2>/dev/null; done
codesign --force -s - "$APP" 2>/dev/null
