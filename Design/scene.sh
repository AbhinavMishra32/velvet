#!/bin/zsh
# Puts a film into the website's transition. See the top of Scene.swift.
set -e
R=${0:A:h:h} T=$(mktemp -d); trap "rm -rf $T" EXIT
swiftc -O "$R/Design/Scene.swift" -o "$T/scene"
"$T/scene" "$R" "$@"
