#!/bin/zsh
# Draws the icon's layers and compiles Design/Velvet.icon into Resources (Assets.car, and Velvet.icns as the fallback). Only needed when the icon changes; build.sh itself needs no Xcode.
set -e; cd "${0:A:h}/.."; export DEVELOPER_DIR=${DEVELOPER_DIR:-/Volumes/T7_MAC/Applications/Xcode-27.3.app/Contents/Developer}; W=$(mktemp -d); I=Design/Velvet.icon/Assets; mkdir -p $I
DEVELOPER_DIR=/Library/Developer/CommandLineTools swiftc -O Design/Screen.swift -o $W/screen; $W/screen color $I/screen.png; $W/screen mono $I/screen-mono.png
xcrun actool "$PWD/Design/Velvet.icon" --compile $W --platform macosx --minimum-deployment-target 26.0 --app-icon Velvet --output-partial-info-plist $W/p.plist --errors --warnings > $W/log || { cat $W/log; exit 1; }
cp $W/Assets.car $W/Velvet.icns Resources/
