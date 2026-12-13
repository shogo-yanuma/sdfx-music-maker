#pragma once

// 歌声の音程補正（ケロケロボイス）と、長さを保ったピッチの変更・音程を保った長さの伸び縮み。Godot に依存しない。
// 1. analyze_pitch: 5ms ごとに基本周波数を調べ（YIN）、声の周期ごとに印（マーク）を付ける。1 人の声（単音）が前提
// 2. tune_pitch: 音階の一番近い音を目標にして、周期 1 つ分の波形を新しい間隔で並べ直す（TD-PSOLA）。
//    声の響き（フォルマント）は変わらない。息や子音（音程の無い所）は、ピッチは変えず長さだけ合わせる（WSOLA）
// 声ではない素材（ドラム・和音など）のピッチと長さは、全体を WSOLA で伸び縮みさせて読む速さを変える

#include "engine_core.h"

#include <cstdint>
#include <vector>

namespace sfx {

struct PitchTrack {
	double rate = 44100.0;
	int64_t frames = 0; // 元の音の長さ（サンプル数）
	int hop = 220; // 1 フレームのサンプル数
	std::vector<float> note; // フレームごとの高さ（MIDI ノート番号、小数あり）。音程の無い所は -1
	struct Segment { // 音程が続いている区間 [begin, end) とその中の周期の印（サンプル位置）
		int64_t begin = 0;
		int64_t end = 0;
		std::vector<double> marks;
	};
	std::vector<Segment> segments;
	std::vector<float> level; // フレームごとの音量（RMS）
	float voiced = 0.0f; // はっきりした音程のある所の割合（音量の重みつき。0..1）。小さければ声ではないとみなす
};

// 歌の 1 音（位置は元の音の長さに対する 0..1）
struct VoiceNote {
	double start = 0.0;
	double end = 0.0;
	float key = 60.0f; // 高さの真ん中（MIDI ノート番号、小数あり）
};

// 1 音ずつの直し。start..end を to_start..to_end に動かし、高さを shift 半音ずらす。全体の長さは変わらず、音の間が伸び縮みする
struct VoiceEdit {
	double start = 0.0;
	double end = 0.0;
	double to_start = 0.0;
	double to_end = 0.0;
	double shift = 0.0;

	bool operator==(const VoiceEdit &o) const {
		return start == o.start && end == o.end && to_start == o.to_start && to_end == o.to_end && shift == o.shift;
	}
};

struct TuneSettings {
	uint16_t scale_mask = 0x0fff; // 使う音（bit 0 = C … bit 11 = B）。0 なら補正しない
	double speed_ms = 0.0; // 補正の速さ（時定数）。0 なら一瞬で吸い付く＝ケロケロ
	float mix = 1.0f; // 0: 元の声だけ / 1: 補正した声だけ
	double semitones = 0.0; // 長さを変えずに動かす高さ
	double stretch = 1.0; // 高さを変えずに伸ばす倍率（2.0 で 2 倍の長さ）
	std::vector<VoiceEdit> notes; // 1 音ずつの直し（時間順。重ならないこと）。あれば必ず声として扱う

	bool operator==(const TuneSettings &o) const {
		return scale_mask == o.scale_mask && speed_ms == o.speed_ms && mix == o.mix && semitones == o.semitones && stretch == o.stretch && notes == o.notes;
	}
};

PitchTrack analyze_pitch(const SampleData &p_src);

// 歌を 1 音ずつに分ける（高さが変わる所・音程が途切れる所・同じ高さでも音量がくぼむ所で切る）
std::vector<VoiceNote> find_voice_notes(const PitchTrack &p_track);

// 補正・ピッチ・長さを反映した写し（長さは元の stretch 倍）
SamplePtr tune_pitch(const SampleData &p_src, const PitchTrack &p_track, const TuneSettings &p_set);

// 声によく合うメジャーの主音（0 = C … 11 = B）。音程が見つからなければ -1
int guess_major_key(const PitchTrack &p_track);

} // namespace sfx
