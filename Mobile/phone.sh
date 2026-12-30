#!/bin/zsh
# Builds Velvet for a real iPhone or iPad. CHECK=1 only compiles, without signing. TEAM=… signs it with your Apple account; DEVICE=… also installs and opens it.
set -e; cd "${0:A:h}"; python3 port.py; D=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; export DEVELOPER_DIR=${DEVELOPER_DIR:-/Volumes/T7_MAC/Applications/Xcode-27.3.app/Contents/Developer}; W=$D/engine/ios; E=$PWD/Engine; S=$(xcrun --sdk iphoneos --show-sdk-path); C=$(xcrun --sdk iphoneos -f clang); T=(-target arm64-apple-ios27.0 -isysroot $S)
source Engine/fresh.sh
A=(-project Velvet.xcodeproj -scheme Velvet -configuration Release -derivedDataPath $D/derived -destination generic/platform=iOS); [ -n "$CHECK" ] && A+=(CODE_SIGNING_ALLOWED=NO) || A+=(-allowProvisioningUpdates DEVELOPMENT_TEAM=${TEAM:?which team signs it?}); [ -n "$ID" ] && A+=(VELVET_ID=$ID)
xcodebuild $A VELVET_ENGINE=$W build > $D/phone.log 2>&1 || { grep -E 'error|Undefined' $D/phone.log | sort -u | cut -c1-300 | head -20; exit 1; }; P=$D/derived/Build/Products/Release-iphoneos/Velvet.app; echo "built $P"
[ -z "$DEVICE" ] || { xcrun devicectl device install app --device "$DEVICE" $P | tail -3; xcrun devicectl device process launch --terminate-existing --device "$DEVICE" ${ID:-local.velvet.mobile} | tail -1; }
