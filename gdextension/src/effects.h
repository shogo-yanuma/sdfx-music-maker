#pragma once

// ミキサートラックに挿すエフェクト。Godot に依存しない。
// - 生成（バッファ確保）はメインスレッドで行い、process() はオーディオスレッドで呼ぶ。
// - パラメータは atomic<float> で、メインスレッドから直接書き換える（構造の差し替えは不要）。
// - パラメータの定義（名前・範囲・既定値）は effect_catalog() にまとめ、UI はそれを見て組み立てる。

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace sfx {

struct ParamInfo {
	std::string name; // 保存・API 用の識別子
	std::string label; // 表示名
	float min = 0.0f;
	float max = 1.0f;
	float def = 0.0f;
	std::string unit; // "Hz", "dB", "ms", "拍" など
	int steps = 0; // > 0 なら離散値（min..max を steps 段階）。選択式の表示にも使う
	bool log = false; // つまみを対数で動かす
	std::vector<std::string> choices; // 選択式の表示名（steps と同数）
	std::string group; // 画面でまとめる見出し（シンセ用。エフェクトでは空）
};

struct EffectInfo {
	std::string type;
	std::string label;
	std::vector<ParamInfo> params;
};

const std::vector<EffectInfo> &effect_catalog();
const EffectInfo *find_effect_info(const std::string &p_type);

// process() に渡す、その時点のエンジンの状態
struct ProcessContext {
	double rate = 44100.0;
	double bpm = 120.0;
	// 曲の位置（トランスゲートなど拍に合わせるエフェクト用）。playing でないときは自分で拍を数える
	bool playing = false;
	double tick = 0.0; // このブロックの先頭の tick
	double ticks_per_frame = 0.0;
	int ppq = 96;
	// サイドチェイン用。各ミキサートラックのエフェクト前の信号（track_count 本）
	const float *const *key_l = nullptr;
	const float *const *key_r = nullptr;
	int track_count = 0;
};

class Effect {
public:
	static constexpr int MAX_PARAMS = 8;

	explicit Effect(const EffectInfo &p_info);
	virtual ~Effect() = default;

	const EffectInfo &info() const { return *info_ptr; }
	int param_index(const std::string &p_name) const;
	void set_param(int p_index, float p_value);
	float get_param(int p_index) const { return params[p_index].load(std::memory_order_relaxed); }
	void set_enabled(bool p_on) { enabled.store(p_on); }
	bool is_enabled() const { return enabled.load(); }

	// p_l, p_r を上書きで処理する（オーディオスレッド）
	virtual void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) = 0;

protected:
	float p(int p_index) const { return get_param(p_index); }

private:
	const EffectInfo *info_ptr;
	std::atomic<float> params[MAX_PARAMS];
	std::atomic<bool> enabled{ true };
};

using EffectPtr = std::shared_ptr<Effect>;

// p_rate はバッファの大きさを決めるために使う（実際の処理は ProcessContext::rate で行う）。
// 未知の種類なら nullptr。
EffectPtr create_effect(const std::string &p_type, double p_rate);

} // namespace sfx
