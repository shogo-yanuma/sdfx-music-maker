#pragma once

// ステレオの float 音声を OGG Vorbis にエンコードする（libvorbis。Godot に依存しない）。

#include <cstdint>
#include <string>
#include <vector>

namespace sfx {

// p_interleaved は L,R,L,R...（p_frames フレーム）。p_quality は -0.1..1.0（0.5 ≈ 160kbps、0.6 ≈ 192kbps）。
// 成功すれば r_out にファイルの中身を入れて true。
bool encode_ogg_vorbis(const float *p_interleaved, int64_t p_frames, int p_rate, float p_quality,
		std::vector<uint8_t> &r_out, std::string &r_error);

} // namespace sfx
