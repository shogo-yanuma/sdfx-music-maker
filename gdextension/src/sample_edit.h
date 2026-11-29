#pragma once

// サンプルの非破壊編集（切り取り・逆再生・フェード・音量）と、波形の表示用データ・音の立ち上がりの検出。
// Godot に依存しない。元の SampleData は変えず、加工した写しを作る。

#include "engine_core.h"

#include <vector>

namespace sfx {

struct SampleEdit {
	double start = 0.0; // 0..1（元の長さに対する位置）
	double end = 1.0;
	bool reverse = false;
	double fade_in_sec = 0.0;
	double fade_out_sec = 0.0;
	float gain = 1.0f; // 倍率
};

// p_src の [start, end) を切り出して加工した写し。逆再生は切り出した範囲を反転してからフェードを掛ける。
// 端のプチノイズを防ぐため、フェードが短くても最低 1ms は掛ける。
SamplePtr make_edited_sample(const SampleData &p_src, const SampleEdit &p_edit);

// 波形の表示用: [from, to)（0..1）を p_buckets に分けた (min, max) の並び（左右の平均）
std::vector<float> waveform_peaks(const SampleData &p_src, double p_from, double p_to, int p_buckets);

// 音の立ち上がり（声の言葉の頭・打音）の位置（0..1）。p_sensitivity 0..1（大きいほど細かく拾う）
std::vector<double> detect_onsets(const SampleData &p_src, double p_sensitivity);

} // namespace sfx
