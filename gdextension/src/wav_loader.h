#pragma once

#include "engine_core.h"

#include <cstddef>
#include <cstdint>
#include <string>

namespace sfx {

// RIFF/WAVE を float の L/R に展開する。
// 対応: PCM 8/16/24/32bit, IEEE float 32bit, WAVE_FORMAT_EXTENSIBLE。
// 3ch 以上は先頭 2ch を使う。
bool decode_wav(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error);

// FLAC（可逆圧縮）を float の L/R に展開する（dr_flac）。3ch 以上は先頭 2ch、モノラルは left だけ。
bool decode_flac(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error);

// 先頭のバイトで WAV / FLAC を見分けて展開する。サンプルの読み込みはこれを使う。
bool decode_audio(const uint8_t *p_data, size_t p_size, SampleData &r_out, std::string &r_error);

} // namespace sfx
