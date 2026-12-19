#pragma once

// 減算シンセ（Godot に依存しない）。
// - SynthPatch: 1 チャンネル分の音色。パラメータは atomic<float> で、メインスレッドから直接書き換える。
// - SynthVoice: 発音中の 1 ノート分の状態。EngineCore の Voice が持ち、オーディオスレッドだけが触る。
//
// 構成: オシレーター 3 基（ユニゾン最大 7・デチューン・パン・位相。3 基目は 1・2 の音量を揺らす AM にもできる）＋サブ → フィルター（専用エンベロープ・LFO）→ アンプ（ADSR）。
// LFO はテンポ同期。再トリガーしない設定では曲の拍に合わせて揺れる（ワブルベース向け）。

#include "effects.h" // ParamInfo

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace sfx {

enum SynthParam {
	SP_OSC1_WAVE,
	SP_OSC1_OCTAVE,
	SP_OSC1_SEMI,
	SP_OSC1_FINE,
	SP_OSC1_LEVEL,
	SP_OSC1_UNISON,
	SP_OSC1_DETUNE,
	SP_OSC1_PAN,
	SP_OSC1_PHASE,
	SP_OSC2_WAVE,
	SP_OSC2_OCTAVE,
	SP_OSC2_SEMI,
	SP_OSC2_FINE,
	SP_OSC2_LEVEL,
	SP_OSC2_UNISON,
	SP_OSC2_DETUNE,
	SP_OSC2_PAN,
	SP_OSC2_PHASE,
	SP_OSC3_WAVE,
	SP_OSC3_OCTAVE,
	SP_OSC3_SEMI,
	SP_OSC3_FINE,
	SP_OSC3_LEVEL,
	SP_OSC3_UNISON,
	SP_OSC3_DETUNE,
	SP_OSC3_PAN,
	SP_OSC3_PHASE,
	SP_OSC3_MODE,
	SP_SUB_LEVEL,
	SP_SPREAD,
	SP_FILTER_MODE,
	SP_CUTOFF,
	SP_RESONANCE,
	SP_FILTER_ENV,
	SP_FENV_ATTACK,
	SP_FENV_DECAY,
	SP_FENV_SUSTAIN,
	SP_FENV_RELEASE,
	SP_AMP_ATTACK,
	SP_AMP_DECAY,
	SP_AMP_SUSTAIN,
	SP_AMP_RELEASE,
	SP_LFO_WAVE,
	SP_LFO_RATE,
	SP_LFO_CUTOFF,
	SP_LFO_PITCH,
	SP_LFO_VOLUME,
	SP_LFO_RETRIG,
	SP_MONO,
	SP_GLIDE,
	SP_VOLUME,
	SP_PHASE_MODE,
	SP_COUNT,
};

const std::vector<ParamInfo> &synth_params(); // SynthParam の順
int synth_param_index(const std::string &p_name);

class SynthPatch {
public:
	SynthPatch();
	void set_param(int p_index, float p_value);
	float get(int p_index) const { return params[p_index].load(std::memory_order_relaxed); }

private:
	std::atomic<float> params[SP_COUNT];
};

using SynthPtr = std::shared_ptr<SynthPatch>;

// render() に渡す、そのブロックのエンジンの状態
struct SynthContext {
	double rate = 44100.0;
	double bpm = 120.0;
	int ppq = 96;
	bool playing = false;
	double block_tick = 0.0; // ブロック先頭の tick（再生中のみ意味がある）
	double ticks_per_frame = 0.0;
	double free_beats = 0.0; // 停止中も進む拍数（LFO を再トリガーしないときの基準）
};

class SynthVoice {
public:
	static constexpr int MAX_UNISON = 7;

	// p_key は MIDI ノート番号。p_legato なら（モノで）エンベロープを最初からにせず、音程だけ移る
	void note_on(const SynthPatch &p_patch, int p_key, double p_rate, uint32_t p_seed, bool p_legato);
	void note_off() { released = true; }
	bool is_released() const { return released; }
	bool is_finished() const { return finished; }
	void set_bend(double p_semitones) { bend = p_semitones; } // オートメーションのピッチ

	// p_out_l/r に加算する。p_gain_l/r はベロシティとパン
	void render(const SynthPatch &p_patch, float *p_out_l, float *p_out_r, int p_from, int p_to,
			float p_gain_l, float p_gain_r, const SynthContext &p_ctx);

private:
	struct Env {
		int stage = 0; // 0 = 停止, 1 = アタック, 2 = ディケイ/サステイン, 3 = リリース
		float level = 0.0f;
	};
	static float run_env(Env &e, bool p_released, float p_a_ms, float p_d_ms, float p_s, float p_r_ms, double p_rate);

	static constexpr int OSCS = 3;
	static constexpr int OSC_PARAMS = SP_OSC2_WAVE - SP_OSC1_WAVE; // 1 基あたりのパラメータの数

	double phase[OSCS][MAX_UNISON] = {};
	double sub_phase = 0.0;
	double lfo_phase = 0.0;
	double key_cur = 60.0; // グライド中は小数
	double key_target = 60.0;
	Env amp, fenv;
	float ic1[2][2] = {}, ic2[2][2] = {}; // [段][L/R]
	uint32_t rng = 1;
	bool released = false;
	bool finished = true;
	int64_t frames_played = 0;
	double bend = 0.0;
};

} // namespace sfx
