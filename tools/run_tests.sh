#!/usr/bin/env bash
# tests/test_*.gd をすべてヘッドレスで実行し、結果をまとめて表示する。
#   tools/run_tests.sh             # 全部
#   tools/run_tests.sh project     # 名前に project を含むものだけ
set -uo pipefail
cd "$(dirname "$0")/.."
# Godot 4.7 の実行ファイル。環境変数 GODOT で指定する（無ければ PATH の godot、~/tools の既定の置き場所の順に探す）
if [ -z "${GODOT:-}" ]; then
	if command -v godot >/dev/null 2>&1; then
		GODOT=godot
	else
		GODOT="$HOME/tools/Godot_v4.7-stable_win64/Godot_v4.7-stable_win64_console.exe"
	fi
fi
if [ ! -x "$GODOT" ] && ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "Godot が見つかりません。GODOT=<Godot 4.7 の console 実行ファイル> を指定してください" >&2
	exit 2
fi

"$GODOT" --headless --path . --import >/dev/null 2>&1

failed=0
for t in tests/test_*${1:-}*.gd; do
	name=$(basename "$t" .gd)
	# スクリプトのコンパイルに失敗すると終了しないので、時間制限を付ける
	out=$(timeout 120 "$GODOT" --headless --path . -s "res://$t" 2>&1)
	result=$(echo "$out" | grep -E "^RESULT:" | tail -1)
	if [[ "$result" == "RESULT: PASS" ]]; then
		echo "PASS  $name"
	else
		failed=$((failed + 1))
		echo "FAIL  $name"
		echo "$out" | grep -E "FAIL|ERROR|SCRIPT" | grep -v "leaked" | sed 's/^/      /'
	fi
done
[ $failed -eq 0 ] && echo "all passed" || echo "$failed failed"
exit $failed
