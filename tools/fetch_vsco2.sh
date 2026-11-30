#!/usr/bin/env bash
# 同梱オーケストラ音源 VSCO 2 Community Edition（CC0、約 3.1GB）を samples/vsco2 に取得する。
# 大きいので git には入れていない（.gitignore）。Godot に取り込ませないよう .gdignore を置く。
# 使い方: tools/fetch_vsco2.sh
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=samples/vsco2
if [ -d "$DEST" ] && ls "$DEST"/*.sfz >/dev/null 2>&1; then
	echo "$DEST は取得済みです"
	exit 0
fi
git clone --depth 1 --branch 1.1.0 https://github.com/sgossner/VSCO-2-CE.git "$DEST"
rm -rf "$DEST/.git"
touch "$DEST/.gdignore"
# ${DEST} と括る（macOS の bash 3.2 は直後の全角文字まで変数名として読んでしまう）
echo "取得しました: ${DEST}（$(find "$DEST" -name '*.sfz' | wc -l) 個の SFZ）"
