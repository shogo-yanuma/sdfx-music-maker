#pragma once

// 歌声の音程補正（ケロケロボイス）。Godot に依存しない。
// 1. analyze_pitch: 5ms ごとに基本周波数を調べ（YIN）、声の周期ごとに印（マーク）を付ける。1 人の声（単音）が前提
// 2. tune_pitch: 音階の一番近い音を目標にして、周期 1 つ分の波形を新しい間隔で並べ直す（TD-PSOLA）。
//    長さと声の響き（フォルマント）は変わらない。息や子音（音程の無い所）は元のまま残す

#include "engine_core.h"

#include <cstdint>
#include <vector>

namespace sfx {

struct PitchTrack {
	double rate = 44100.0;
	int hop = 220; // 1 フレームのサンプル数
	std::vector<float> note; // フレームごとの高さ（MIDI ノート番号、小数あり）。音程の無い所は -1
	struct Segment { // 音程が続いている区間 [begin, end) とその中の周期の印（サンプル位置）
		int64_t begin = 0;
		int64_t end = 0;
		std::vector<double> marks;
	};
	std::vector<Segment> segments;
};

struct TuneSettings {
	uint16_t scale_mask = 0x0fff; // 使う音（bit 0 = C … bit 11 = B）
	double speed_ms = 0.0; // 補正の速さ（時定数）。0 なら一瞬で吸い付く＝ケロケロ
	float mix = 1.0f; // 0: 元の声だけ / 1: 補正した声だけ
};

PitchTrack analyze_pitch(const SampleData &p_src);

// 補正後の高さ（フレームごと。音程の無い所は -1）
std::vector<float> tuned_notes(const PitchTrack &p_track, const TuneSettings &p_set);

// 補正した写し（長さは元と同じ）
SamplePtr tune_pitch(const SampleData &p_src, const PitchTrack &p_track, const TuneSettings &p_set);

// 声によく合うメジャーの主音（0 = C … 11 = B）。音程が見つからなければ -1
int guess_major_key(const PitchTrack &p_track);

} // namespace sfx
