#!/bin/bash
# dmg 창 꾸밈(화살표 배경, 아이콘 위치)에 쓰는 dmgbuild 를 tools/.venv 에 설치. 처음 한 번만.
set -euo pipefail
cd "$(dirname "$0")"
python3 -m venv .venv
.venv/bin/pip install -q dmgbuild
echo "설치됨: tools/.venv/bin/dmgbuild"
