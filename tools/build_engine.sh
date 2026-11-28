#!/usr/bin/env bash
# 音声エンジン（GDExtension）をビルドして bin/ に DLL を出力する。
#   tools/build_engine.sh            # debug（エディタ・開発用）
#   tools/build_engine.sh release    # release（書き出し用）
set -euo pipefail
cd "$(dirname "$0")/../gdextension"

if [ ! -f godot-cpp/CMakeLists.txt ]; then
	git submodule update --init --recursive
fi

case "${1:-debug}" in
	debug)   target=template_debug;   config=Debug ;;
	release) target=template_release; config=Release ;;
	*) echo "usage: $0 [debug|release]"; exit 1 ;;
esac

build_dir="build/${1:-debug}"
cmake -S . -B "$build_dir" -G "Visual Studio 17 2022" -A x64 -DGODOTCPP_TARGET="$target"
cmake --build "$build_dir" --config "$config" --target sfx_engine -j 8
