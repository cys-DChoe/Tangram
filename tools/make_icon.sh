#!/bin/bash
# resources/AppIcon.icns, resources/icon-preview.png 생성
set -euo pipefail
cd "$(dirname "$0")/.."
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
swiftc -O -o "$W/mk" tools/make_icon.swift
"$W/mk" "$W/AppIcon.iconset"
iconutil -c icns -o resources/AppIcon.icns "$W/AppIcon.iconset"
cp "$W/AppIcon.iconset/icon_256x256@2x.png" resources/icon-preview.png
echo "만듦: resources/AppIcon.icns"
