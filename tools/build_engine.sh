#!/usr/bin/env bash
# 音声エンジン（GDExtension）をビルドして bin/ にライブラリを出力する。
#   tools/build_engine.sh            # debug（エディタ・開発用）
#   tools/build_engine.sh release    # release（書き出し用）
#   tools/build_engine.sh android [debug|release]  # Android（実機の arm64 とエミュレーターの x86_64。Android SDK の NDK を使う）
# Windows（Git Bash など）は Visual Studio、macOS / Linux は Ninja（無ければ Unix Makefiles）でビルドする。
# macOS は arm64 と x86_64 のユニバーサルバイナリ（bin/sfx_engine.macos.<target>.universal.dylib）を作る。
# Windows のジェネレータは SFX_VS_GENERATOR で変えられる（空にすると CMake が入っている Visual Studio を選ぶ。GitHub Actions 用）。
set -euo pipefail
cd "$(dirname "$0")/../gdextension"

if [ ! -f godot-cpp/CMakeLists.txt ] || [ ! -f thirdparty/ogg/CMakeLists.txt ] || [ ! -f thirdparty/vorbis/lib/vorbisenc.c ]; then
	git submodule update --init --recursive
fi

# Android: SDK（ANDROID_HOME、無ければ OS の既定の場所）の NDK のいちばん新しい版と、SDK 付属の ninja を使う
if [ "${1:-}" = android ]; then
	mode="${2:-debug}"
	case "$mode" in
		debug)   target=template_debug;   config=RelWithDebInfo ;;
		release) target=template_release; config=Release ;;
		*) echo "usage: $0 android [debug|release]"; exit 1 ;;
	esac
	sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
	if [ -z "$sdk" ]; then
		case "$(uname -s)" in
			Darwin) sdk="$HOME/Library/Android/sdk" ;;
			MINGW* | MSYS* | CYGWIN*) sdk="$LOCALAPPDATA/Android/Sdk" ;;
			*) sdk="$HOME/Android/Sdk" ;;
		esac
	fi
	ndk="$(ls -d "$sdk"/ndk/*/ 2>/dev/null | sort -V | tail -1)"
	if [ -z "$ndk" ]; then
		echo "Android の NDK が見つかりません（$sdk/ndk）。Android Studio の SDK Manager で NDK を入れてください"; exit 1
	fi
	ninja_bin="$(command -v ninja || ls "$sdk"/cmake/*/bin/ninja* 2>/dev/null | sort -V | tail -1)"
	for abi in arm64-v8a x86_64; do
		build_dir="build/android_${abi%%-*}_$mode"
		cmake -S . -B "$build_dir" -G Ninja -DCMAKE_MAKE_PROGRAM="$ninja_bin" \
			-DCMAKE_TOOLCHAIN_FILE="${ndk}build/cmake/android.toolchain.cmake" -DANDROID_ABI=$abi -DANDROID_PLATFORM=android-24 \
			-DCMAKE_BUILD_TYPE="$config" -DGODOTCPP_TARGET="$target"
		cmake --build "$build_dir" --target sfx_engine -j 8
	done
	exit 0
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
