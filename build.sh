#!/bin/bash
# Tangram.app 빌드 → dist/Tangram.dmg (열면 앱 + Applications 바로가기, 끌어다 놓으면 설치)
# 서명: 키체인에 "Tangram Signing" 또는 "Mission Slider Signing"(자체 서명) 인증서가 있으면 그걸로, 없으면 임시 서명(ad-hoc).
#   같은 인증서로 서명한 버전끼리는 손쉬운 사용 권한이 유지됨. 임시 서명은 업데이트할 때마다 권한을 다시 켜야 함.
# ./build.sh --install  : 빌드 후 ~/Applications 에도 바로 설치하고 실행 (개발용)
set -euo pipefail
cd "$(dirname "$0")"
VER=$(cat VERSION)
MINOS=14.0
# iCloud 로 동기화되는 폴더 안에서는 Finder 정보가 붙어 서명이 깨져서, 임시 폴더에서 만든 뒤 dmg 만 가져옴
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
rm -rf dist && mkdir -p dist

SIGN_ID="-"
for ID in "Tangram Signing" "Mission Slider Signing"; do
  if security find-identity -p codesigning 2>/dev/null | grep -q "\"$ID\""; then SIGN_ID="$ID"; break; fi
done
if [ "$SIGN_ID" = "-" ]; then echo "서명: 임시(ad-hoc) — 업데이트할 때마다 손쉬운 사용 권한을 다시 켜야 함"; else echo "서명: $SIGN_ID"; fi

APP="$WORK/dmg/Tangram.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos$MINOS" -o "$WORK/Tangram-$arch" src/*.swift
done
lipo -create -output "$APP/Contents/MacOS/Tangram" "$WORK/Tangram-arm64" "$WORK/Tangram-x86_64"
cp resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.choeyuesub.tangram</string>
  <key>CFBundleName</key><string>Tangram</string>
  <key>CFBundleDisplayName</key><string>Tangram</string>
  <key>CFBundleExecutable</key><string>Tangram</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>$MINOS</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
PL
xattr -cr "$APP"
codesign --force --sign "$SIGN_ID" --identifier com.choeyuesub.tangram "$APP"
codesign --verify "$APP"

# dmg: 열면 왼쪽에 앱, 오른쪽에 Applications, 가운데 화살표 (Mission Slider 와 같은 배치)
if [ -x tools/.venv/bin/dmgbuild ]; then
  tools/.venv/bin/dmgbuild -s tools/dmg_settings.py -D app="$APP" -D bg="$PWD/resources/dmg-background.tiff" \
    "Tangram" "$WORK/Tangram.dmg" >/dev/null
else
  echo "(tools/setup_dmgbuild.sh 를 한 번 실행하면 dmg 창에 화살표 배경이 들어감)"
  ln -s /Applications "$WORK/dmg/Applications"
  hdiutil create -quiet -volname "Tangram" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$WORK/Tangram.dmg"
fi
codesign --force --sign "$SIGN_ID" "$WORK/Tangram.dmg" 2>/dev/null || true
cp "$WORK/Tangram.dmg" dist/
echo "만듦: dist/Tangram.dmg (버전 $VER, macOS $MINOS 이상)"

if [ "${1:-}" = "--install" ]; then
  pkill -x Tangram 2>/dev/null || true; sleep 0.3
  mkdir -p ~/Applications && rm -rf ~/Applications/Tangram.app && ditto "$APP" ~/Applications/Tangram.app
  open ~/Applications/Tangram.app
  echo "설치: ~/Applications/Tangram.app"
fi
