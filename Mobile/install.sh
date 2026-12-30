#!/bin/zsh
# Waits until the iPhone or iPad can be reached, then signs Velvet for it, installs it and opens it. install.sh <UDID> <team> [minutes]
cd "${0:A:h}"; export DEVELOPER_DIR=${DEVELOPER_DIR:-/Volumes/T7_MAC/Applications/Xcode-27.3.app/Contents/Developer}; U=$1; D=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; END=$((SECONDS + ${3:-30} * 60)); ID=${ID:-local.velvet.mobile}
until xcrun devicectl device info lockState --device $U > $D/install.log 2>&1; do [ $SECONDS -lt $END ] || { echo "never reachable: $(grep ERROR $D/install.log | head -1)"; exit 1; }; sleep 4; done; echo reachable   # asks the device itself, so a remembered one doesn't count
python3 port.py; source Engine/fresh.sh || { echo "engine failed"; exit 2; }
xcodebuild -project Velvet.xcodeproj -scheme Velvet -configuration Release -derivedDataPath $D/derived -destination "id=$U" -allowProvisioningUpdates -allowProvisioningDeviceRegistration DEVELOPMENT_TEAM=$2 VELVET_ENGINE=$W build > $D/phone.log 2>&1 || { echo "build failed"; grep error $D/phone.log | sort -u | cut -c1-300 | head; exit 2; }; echo signed
xcrun devicectl device install app --device $U $D/derived/Build/Products/Release-iphoneos/Velvet.app > $D/install.log 2>&1 || { echo "install failed"; grep -E 'ERROR|Reason|Suggestion' $D/install.log | cut -c1-300; exit 3; }; echo installed
xcrun devicectl device process launch --terminate-existing --device $U $ID > $D/install.log 2>&1 && echo opened || { echo "couldn't open it"; grep -E 'ERROR|Reason|Suggestion|trust' $D/install.log | cut -c1-300; exit 4; }
