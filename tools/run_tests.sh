#!/usr/bin/env bash
# tests/test_*.gd をすべてヘッドレスで実行し、結果をまとめて表示する。
#   tools/run_tests.sh             # 全部
#   tools/run_tests.sh project     # 名前に project を含むものだけ
set -uo pipefail
cd "$(dirname "$0")/.."
# Godot 4.7 の実行ファイル。環境変数 GODOT で指定する（無ければ PATH の godot、OS ごとの既定の置き場所の順に探す）
if [ -z "${GODOT:-}" ]; then
	if command -v godot >/dev/null 2>&1; then
		GODOT=godot
	elif [ "$(uname -s)" = Darwin ]; then
		# /Applications/Godot*.app のうち名前が最も新しいもの（Godot_v4.7.2.app など）
		app=$(ls -d /Applications/Godot*.app 2>/dev/null | sort -V | tail -1)
		GODOT="${app:-/Applications/Godot.app}/Contents/MacOS/Godot"
	else
		GODOT="$HOME/tools/Godot_v4.7-stable_win64/Godot_v4.7-stable_win64_console.exe"
	fi
fi
if [ ! -x "$GODOT" ] && ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "Godot が見つかりません。GODOT=<Godot 4.7 の実行ファイル（Windows は console 版）> を指定してください" >&2
	exit 2
fi

# スクリプトのコンパイルに失敗すると終了しないので時間制限を付ける。macOS には timeout が無い（coreutils の gtimeout はある場合がある）
if command -v timeout >/dev/null 2>&1; then
	run_limited() { timeout "$@"; }
elif command -v gtimeout >/dev/null 2>&1; then
	run_limited() { gtimeout "$@"; }
else
	run_limited() {
		local secs=$1; shift
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$secs" "$@"
	}
fi

"$GODOT" --headless --path . --import >/dev/null 2>&1

failed=0
for t in tests/test_*${1:-}*.gd; do
	name=$(basename "$t" .gd)
	out=$(run_limited 120 "$GODOT" --headless --path . -s "res://$t" 2>&1)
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
