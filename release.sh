#!/bin/bash
# 빌드해서 GitHub 릴리스(v<버전>)로 올림. 먼저 VERSION 을 올리고 커밋·푸시해 둘 것.
set -euo pipefail
cd "$(dirname "$0")"
VER=$(cat VERSION)
./build.sh
gh release create "v$VER" dist/Tangram.dmg --title "Tangram $VER" --generate-notes
