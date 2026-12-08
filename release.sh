#!/bin/bash
# 빌드해서 GitHub 릴리스(v<버전>)로 올림. 먼저 VERSION 을 올리고 커밋·푸시해 둘 것.
# 패치 내용: notes/<버전>.md 가 있으면 그걸, 없으면 마지막 커밋 메시지 본문을 씀 (앱 업데이트 창에 그대로 보임)
set -euo pipefail
cd "$(dirname "$0")"
VER=$(cat VERSION)
./build.sh
NOTES=$(mktemp); trap 'rm -f "$NOTES"' EXIT
if [ -f "notes/$VER.md" ]; then
  cat "notes/$VER.md" > "$NOTES"
else
  git log -1 --format=%b > "$NOTES"
  [ -s "$NOTES" ] || git log -1 --format=%B > "$NOTES"
fi
# AI 도구 서명 줄은 뺌
grep -viE 'cl[a]ude|anthr[o]pic' "$NOTES" > "$NOTES.tmp" || true
mv "$NOTES.tmp" "$NOTES"
[ -n "$(tr -d '[:space:]' < "$NOTES")" ] || echo "- Tangram $VER" > "$NOTES"
gh release create "v$VER" dist/Tangram.dmg --title "Tangram $VER" --notes-file "$NOTES"
