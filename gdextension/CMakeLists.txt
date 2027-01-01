cmake_minimum_required(VERSION 3.17)
project(sfx_engine LANGUAGES C CXX)

# godot-cpp に同梱されている Godot 4.7 の API 定義を使う（4.7 以降で読み込める。プロジェクトは 4.8 で開いている）
set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot API version" FORCE)
add_subdirectory(godot-cpp)

# OGG Vorbis のエンコーダ（曲の書き出し用）とデコーダ（SF3 の録音）。libogg は CMake のまま、libvorbis はソースを直接ビルドする
# （libvorbis の CMake は find_package(Ogg) を必須にしていて、サブディレクトリから使いにくいため）
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(INSTALL_DOCS OFF CACHE BOOL "" FORCE)
set(INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(INSTALL_CMAKE_PACKAGE_MODULE OFF CACHE BOOL "" FORCE)
# libogg 1.3.5 の cmake_minimum_required(VERSION 2.8.12) は CMake 4 以降で拒否されるため、ポリシーの下限を上げて通す
set(CMAKE_POLICY_VERSION_MINIMUM 3.5)
add_subdirectory(thirdparty/ogg EXCLUDE_FROM_ALL)
unset(CMAKE_POLICY_VERSION_MINIMUM)
set(VORBIS_DIR ${CMAKE_CURRENT_SOURCE_DIR}/thirdparty/vorbis)
add_library(vorbis_enc STATIC
    ${VORBIS_DIR}/lib/analysis.c ${VORBIS_DIR}/lib/bitrate.c ${VORBIS_DIR}/lib/block.c
    ${VORBIS_DIR}/lib/codebook.c ${VORBIS_DIR}/lib/envelope.c ${VORBIS_DIR}/lib/floor0.c
    ${VORBIS_DIR}/lib/floor1.c ${VORBIS_DIR}/lib/info.c ${VORBIS_DIR}/lib/lookup.c
    ${VORBIS_DIR}/lib/lpc.c ${VORBIS_DIR}/lib/lsp.c ${VORBIS_DIR}/lib/mapping0.c
    ${VORBIS_DIR}/lib/mdct.c ${VORBIS_DIR}/lib/psy.c ${VORBIS_DIR}/lib/registry.c
    ${VORBIS_DIR}/lib/res0.c ${VORBIS_DIR}/lib/sharedbook.c ${VORBIS_DIR}/lib/smallft.c
    ${VORBIS_DIR}/lib/synthesis.c ${VORBIS_DIR}/lib/vorbisenc.c ${VORBIS_DIR}/lib/window.c
    ${VORBIS_DIR}/lib/vorbisfile.c
)
target_include_directories(vorbis_enc PUBLIC ${VORBIS_DIR}/include PRIVATE ${VORBIS_DIR}/lib)
target_link_libraries(vorbis_enc PUBLIC ogg)
if(MSVC)
    target_compile_definitions(vorbis_enc PRIVATE _USE_MATH_DEFINES _CRT_SECURE_NO_WARNINGS)
    target_compile_options(vorbis_enc PRIVATE /wd4244 /wd4267 /wd4305 /wd4996)
endif()

add_library(sfx_engine SHARED
    src/register_types.cpp
    src/engine_core.cpp
    src/effects.cpp
    src/synth.cpp
    src/ogg_writer.cpp
    src/wav_loader.cpp
    src/flac_loader.cpp
    src/sample_edit.cpp
    src/pitch_tune.cpp
    src/sf2.cpp
    src/sfx_engine_stream.cpp
)

target_link_libraries(sfx_engine PRIVATE godot-cpp vorbis_enc)

get_target_property(GODOTCPP_SUFFIX godot-cpp GODOTCPP_SUFFIX)

set(SFX_OUTPUT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../bin/")

set_target_properties(sfx_engine PROPERTIES
    CXX_STANDARD 17
    CXX_EXTENSIONS OFF
    POSITION_INDEPENDENT_CODE ON
    LIBRARY_OUTPUT_DIRECTORY "$<1:${SFX_OUTPUT_DIR}>"
    RUNTIME_OUTPUT_DIRECTORY "$<1:${SFX_OUTPUT_DIR}>"
    PDB_OUTPUT_DIRECTORY     "$<1:${SFX_OUTPUT_DIR}>"
    OUTPUT_NAME "sfx_engine${GODOTCPP_SUFFIX}"
    PREFIX ""
)

# Android は .so の名前が lib で始まらないと APK に入れられない（Godot の書き出しが拒否する）
if(ANDROID)
    set_target_properties(sfx_engine PROPERTIES PREFIX "lib")
endif()

# ソースは UTF-8（エフェクト名などの日本語の文字列リテラルを含む）
if(MSVC)
    target_compile_options(sfx_engine PRIVATE /utf-8)
endif()
