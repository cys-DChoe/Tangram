#!/bin/bash
# resources/dmg-background.tiff 다시 만들기 (1배 + 2배를 한 파일에)
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
xcrun clang -fobjc-arc -framework Cocoa tools/make_dmg_bg.m -o "$T/mk"
"$T/mk" "$T"
tiffutil -cathidpicheck "$T/bg.png" "$T/bg@2x.png" -out resources/dmg-background.tiff 2>/dev/null
cp "$T/bg.png" resources/dmg-background-preview.png
rm -rf "$T"
echo "만듦: resources/dmg-background.tiff"
