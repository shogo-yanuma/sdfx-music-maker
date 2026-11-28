cmake_minimum_required(VERSION 3.17)
project(sfx_engine LANGUAGES CXX)

# godot-cpp に同梱されている Godot 4.7 の API 定義を使う
set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot API version" FORCE)
add_subdirectory(godot-cpp)

add_library(sfx_engine SHARED
    src/register_types.cpp
    src/engine_core.cpp
    src/effects.cpp
    src/synth.cpp
    src/wav_loader.cpp
    src/sfx_engine_stream.cpp
)

target_link_libraries(sfx_engine PRIVATE godot-cpp)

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
)

# ソースは UTF-8（エフェクト名などの日本語の文字列リテラルを含む）
if(MSVC)
    target_compile_options(sfx_engine PRIVATE /utf-8)
endif()
