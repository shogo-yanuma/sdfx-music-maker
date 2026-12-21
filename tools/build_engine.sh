#!/usr/bin/env bash
# 音声エンジン（GDExtension）をビルドして bin/ にライブラリを出力する。
#   tools/build_engine.sh            # debug（エディタ・開発用）
#   tools/build_engine.sh release    # release（書き出し用）
# Windows（Git Bash など）は Visual Studio、macOS / Linux は Ninja（無ければ Unix Makefiles）でビルドする。
# macOS は arm64 と x86_64 のユニバーサルバイナリ（bin/sfx_engine.macos.<target>.universal.dylib）を作る。
# Windows のジェネレータは SFX_VS_GENERATOR で変えられる（空にすると CMake が入っている Visual Studio を選ぶ。GitHub Actions 用）。
set -euo pipefail
cd "$(dirname "$0")/../gdextension"

if [ ! -f godot-cpp/CMakeLists.txt ] || [ ! -f thirdparty/ogg/CMakeLists.txt ] || [ ! -f thirdparty/vorbis/lib/vorbisenc.c ]; then
	git submodule update --init --recursive
fi

case "${1:-debug}" in
	# 開発用も最適化する（シンセを多く鳴らすとリアルタイム再生が間に合わず、書き出しも遅いため）。デバッグ情報は残す
	debug)   target=template_debug;   config=RelWithDebInfo ;;
	release) target=template_release; config=Release ;;
	*) echo "usage: $0 [debug|release]"; exit 1 ;;
esac

build_dir="build/${1:-debug}"
case "$(uname -s)" in
	MINGW* | MSYS* | CYGWIN*)
		vs_gen="${SFX_VS_GENERATOR-Visual Studio 17 2022}"
		if [ -n "$vs_gen" ]; then
			cmake -S . -B "$build_dir" -G "$vs_gen" -A x64 -DGODOTCPP_TARGET="$target"
		else
			cmake -S . -B "$build_dir" -A x64 -DGODOTCPP_TARGET="$target"
		fi
		;;
	*)
		if command -v ninja >/dev/null 2>&1; then generator=Ninja; else generator="Unix Makefiles"; fi
		extra=()
		if [ "$(uname -s)" = Darwin ]; then
			extra+=(-DCMAKE_OSX_ARCHITECTURES="arm64;x86_64")
		fi
		cmake -S . -B "$build_dir" -G "$generator" -DCMAKE_BUILD_TYPE="$config" -DGODOTCPP_TARGET="$target" ${extra[@]+"${extra[@]}"}
		;;
esac
cmake --build "$build_dir" --config "$config" --target sfx_engine -j 8
