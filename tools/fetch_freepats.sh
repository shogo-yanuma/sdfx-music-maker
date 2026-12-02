#!/usr/bin/env bash
# ギター・ベースのマルチサンプル音源（FreePats、CC0）を samples/freepats に取得する（展開後 約 650MB）。
#   guitar_clean: FSBS Electric Guitar Clean #1（Fender のエレキギター、通常版。強さ 2 段階・4 種類のランダム）
#   bass_finger / bass_pick: Bass Guitar YR（Yamaha RBX のベース、指弾き／ピック弾き）
# 大きいので git には入れていない（.gitignore）。Godot に取り込ませないよう .gdignore を置く。
# 7z 形式なので 7-Zip が必要（Windows: 7-Zip をインストール、macOS: brew install sevenzip）。
# 使い方: tools/fetch_freepats.sh
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=samples/freepats

SEVENZIP=""
for c in 7z 7zz 7za "/c/Program Files/7-Zip/7z.exe" "/c/Program Files (x86)/7-Zip/7z.exe"; do
	if command -v "$c" >/dev/null 2>&1; then
		SEVENZIP="$c"
		break
	fi
done
if [ -z "$SEVENZIP" ]; then
	echo "7-Zip が見つかりません（Windows: 7-Zip をインストール、macOS: brew install sevenzip）" >&2
	exit 2
fi

# 置き場所の名前 と ダウンロード元（FreePats のページ: https://freepats.zenvoid.org/ElectricGuitar/）
ITEMS="
guitar_clean https://github.com/freepats/electric-guitar-FSBS-clean/releases/download/2026-08-07/EGuitarFSBS-clean-SFZ+WAV-20260807.7z
bass_finger https://github.com/freepats/electric-bass-YR/releases/download/2019-09-30/FingerBassYR-SFZ+WAV-20190930.7z
bass_pick https://github.com/freepats/electric-bass-YR/releases/download/2019-09-30/PickedBassYR-SFZ+WAV-20190930.7z
"

mkdir -p "$DEST"
touch "$DEST/.gdignore"
tmp="$DEST/.download"
echo "$ITEMS" | while read -r name url; do
	[ -z "$name" ] && continue
	if ls "$DEST/$name"/*.sfz >/dev/null 2>&1; then
		echo "${name} は取得済みです"
		continue
	fi
	rm -rf "$tmp"
	mkdir -p "$tmp"
	echo "取得中: ${name}（${url##*/}）"
	curl -fL --progress-bar -o "$tmp/a.7z" "$url"
	"$SEVENZIP" x -y -o"$tmp/x" "$tmp/a.7z" >/dev/null
	# アーカイブの中は「名前 SFZ+WAV-日付/」のフォルダ 1 つ。中身を $DEST/$name に移す
	inner="$(find "$tmp/x" -name '*.sfz' -print -quit)"
	if [ -z "$inner" ]; then
		echo "SFZ が見つかりません: ${url}" >&2
		exit 1
	fi
	rm -rf "${DEST:?}/$name"
	mv "$(dirname "$inner")" "$DEST/$name"
	rm -rf "$tmp"
done
rm -rf "$tmp"
echo "取得しました: ${DEST}（$(find "$DEST" -name '*.sfz' | wc -l | tr -d ' ') 個の SFZ）"
