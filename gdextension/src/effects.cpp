#include "effects.h"

#include <algorithm>
#include <cmath>

namespace sfx {

namespace {

constexpr float PI_F = 3.14159265358979f;

inline float db_to_lin(float p_db) { return std::pow(10.0f, p_db / 20.0f); }
inline float lin_to_db(float p_lin) { return 20.0f * std::log10(std::max(p_lin, 1e-9f)); }

// 時定数（秒）から 1 サンプルあたりの追従係数を求める
inline float follow_coef(double p_sec, double p_rate) {
	if (p_sec <= 0.0) {
		return 1.0f;
	}
	return (float)(1.0 - std::exp(-1.0 / (p_sec * p_rate)));
}

// 1 次のローパス（カットオフ Hz）の係数
inline float onepole_coef(double p_hz, double p_rate) {
	return (float)(1.0 - std::exp(-2.0 * 3.14159265358979 * p_hz / p_rate));
}

ParamInfo param(const char *p_name, const char *p_label, float p_min, float p_max, float p_def, const char *p_unit, bool p_log = false) {
	ParamInfo pi;
	pi.name = p_name;
	pi.label = p_label;
	pi.min = p_min;
	pi.max = p_max;
	pi.def = p_def;
	pi.unit = p_unit;
	pi.log = p_log;
	return pi;
}

ParamInfo choice(const char *p_name, const char *p_label, float p_min, float p_def, std::vector<std::string> p_choices) {
	ParamInfo pi;
	pi.name = p_name;
	pi.label = p_label;
	pi.min = p_min;
	pi.steps = (int)p_choices.size();
	pi.max = p_min + (float)(pi.steps - 1);
	pi.def = p_def;
	pi.choices = std::move(p_choices);
	return pi;
}

std::vector<EffectInfo> build_catalog() {
	std::vector<EffectInfo> c;

	c.push_back({ "filter", "フィルター", {
		choice("mode", "種類", 0.0f, 0.0f, { "ローパス", "ハイパス", "バンドパス" }),
		param("cutoff", "周波数", 20.0f, 20000.0f, 2000.0f, "Hz", true),
		param("resonance", "レゾナンス", 0.0f, 1.0f, 0.2f, ""),
	} });

	c.push_back({ "eq", "EQ", {
		param("low", "低域", -24.0f, 12.0f, 0.0f, "dB"),
		param("mid", "中域", -24.0f, 12.0f, 0.0f, "dB"),
		param("mid_freq", "中域の周波数", 200.0f, 8000.0f, 1000.0f, "Hz", true),
		param("high", "高域", -24.0f, 12.0f, 0.0f, "dB"),
	} });

	{
		ParamInfo time = param("time", "時間", 0.125f, 2.0f, 0.75f, "拍");
		time.steps = 16; // 1/32 音符（0.125 拍）刻み
		c.push_back({ "delay", "ディレイ", {
			time,
			param("feedback", "フィードバック", 0.0f, 0.95f, 0.4f, ""),
			param("wet", "ウェット", 0.0f, 1.0f, 0.3f, ""),
			choice("pingpong", "ピンポン", 0.0f, 1.0f, { "オフ", "オン" }),
			param("tone", "トーン", 500.0f, 20000.0f, 8000.0f, "Hz", true),
		} });
	}

	c.push_back({ "reverb", "リバーブ", {
		param("size", "広さ", 0.0f, 1.0f, 0.6f, ""),
		param("damp", "ダンプ", 0.0f, 1.0f, 0.4f, ""),
		param("width", "ステレオ幅", 0.0f, 1.0f, 1.0f, ""),
		param("wet", "ウェット", 0.0f, 1.0f, 0.25f, ""),
		param("lowcut", "ローカット", 20.0f, 1000.0f, 200.0f, "Hz", true),
	} });

	{
		std::vector<std::string> sc = { "なし", "マスター" };
		for (int i = 1; i <= 32; ++i) {
			sc.push_back(std::to_string(i));
		}
		c.push_back({ "compressor", "コンプレッサー", {
			param("threshold", "スレッショルド", -60.0f, 0.0f, -18.0f, "dB"),
			param("ratio", "レシオ", 1.0f, 20.0f, 4.0f, ":1", true),
			param("attack", "アタック", 0.1f, 100.0f, 5.0f, "ms", true),
			param("release", "リリース", 10.0f, 1000.0f, 120.0f, "ms", true),
			param("makeup", "メイクアップ", 0.0f, 24.0f, 0.0f, "dB"),
			choice("sidechain", "サイドチェイン", -1.0f, -1.0f, sc),
		} });
	}

	c.push_back({ "distortion", "ディストーション", {
		param("drive", "ドライブ", 0.0f, 36.0f, 12.0f, "dB"),
		param("tone", "トーン", 1000.0f, 20000.0f, 12000.0f, "Hz", true),
		param("output", "出力", -24.0f, 6.0f, -6.0f, "dB"),
		param("mix", "ミックス", 0.0f, 1.0f, 1.0f, ""),
	} });

	c.push_back({ "chorus", "コーラス", {
		param("rate", "速さ", 0.05f, 5.0f, 0.8f, "Hz", true),
		param("depth", "深さ", 0.0f, 1.0f, 0.5f, ""),
		param("delay", "ディレイ", 5.0f, 30.0f, 12.0f, "ms"),
		param("width", "ステレオ幅", 0.0f, 1.0f, 1.0f, ""),
		param("mix", "ミックス", 0.0f, 1.0f, 0.5f, ""),
	} });

	c.push_back({ "flanger", "フランジャー", {
		param("rate", "速さ", 0.02f, 5.0f, 0.25f, "Hz", true),
		param("depth", "深さ", 0.0f, 1.0f, 0.7f, ""),
		param("feedback", "フィードバック", -0.95f, 0.95f, 0.6f, ""),
		param("mix", "ミックス", 0.0f, 1.0f, 0.5f, ""),
	} });

	c.push_back({ "phaser", "フェイザー", {
		param("rate", "速さ", 0.02f, 5.0f, 0.4f, "Hz", true),
		param("depth", "深さ", 0.0f, 1.0f, 0.8f, ""),
		param("feedback", "フィードバック", 0.0f, 0.9f, 0.5f, ""),
		choice("stages", "段数", 0.0f, 1.0f, { "4", "8", "12" }),
		param("mix", "ミックス", 0.0f, 1.0f, 0.5f, ""),
	} });

	{
		ParamInfo bits = param("bits", "ビット数", 1.0f, 16.0f, 6.0f, "bit");
		bits.steps = 16;
		c.push_back({ "bitcrusher", "ビットクラッシャー", {
			bits,
			param("rate", "サンプルレート", 200.0f, 44100.0f, 8000.0f, "Hz", true),
			param("mix", "ミックス", 0.0f, 1.0f, 1.0f, ""),
			param("output", "出力", -24.0f, 6.0f, 0.0f, "dB"),
		} });
	}

	c.push_back({ "trancegate", "トランスゲート", {
		choice("rate", "刻み", 0.0f, 2.0f, { "1/4", "1/8", "1/16", "1/32", "1/8 3連", "1/16 3連", "付点 1/8" }),
		param("duty", "長さ", 0.05f, 1.0f, 0.5f, ""),
		param("smooth", "なめらかさ", 0.5f, 30.0f, 3.0f, "ms", true),
		param("depth", "深さ", 0.0f, 1.0f, 1.0f, ""),
	} });

	{
		std::vector<std::string> tracks = { "なし" };
		for (int i = 1; i <= 32; ++i) {
			tracks.push_back(std::to_string(i));
		}
		c.push_back({ "vocoder", "ボコーダー", {
			choice("voice", "声のトラック", 0.0f, 0.0f, tracks),
			choice("bands", "帯域の数", 0.0f, 3.0f, { "8", "12", "16", "24", "32" }),
			param("formant", "声質", -12.0f, 12.0f, 0.0f, "半音"),
			param("response", "反応", 4.0f, 200.0f, 20.0f, "ms", true),
			param("consonant", "子音", 0.0f, 1.0f, 0.5f, ""),
			param("gate", "ゲート", -70.0f, -10.0f, -40.0f, "dB"),
			param("dry", "元の声", 0.0f, 1.0f, 0.0f, ""),
			param("output", "出力", -24.0f, 12.0f, 0.0f, "dB"),
		} });
	}

	c.push_back({ "limiter", "リミッター", {
		param("gain", "入力ゲイン", 0.0f, 12.0f, 0.0f, "dB"),
		param("ceiling", "シーリング", -12.0f, 0.0f, -0.3f, "dB"),
		param("release", "リリース", 10.0f, 500.0f, 60.0f, "ms", true),
	} });

	return c;
}

// RBJ のバイクアッド（ステレオ、転置直接形 II）
struct Biquad {
	float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
	float z1[2] = {}, z2[2] = {};

	float run(float p_x, int p_ch) {
		const float y = b0 * p_x + z1[p_ch];
		z1[p_ch] = b1 * p_x - a1 * y + z2[p_ch];
		z2[p_ch] = b2 * p_x - a2 * y;
		return y;
	}

	void set(double p_b0, double p_b1, double p_b2, double p_a0, double p_a1, double p_a2) {
		b0 = (float)(p_b0 / p_a0);
		b1 = (float)(p_b1 / p_a0);
		b2 = (float)(p_b2 / p_a0);
		a1 = (float)(p_a1 / p_a0);
		a2 = (float)(p_a2 / p_a0);
	}

	void low_shelf(double p_fc, double p_db, double p_rate) {
		const double A = std::pow(10.0, p_db / 40.0);
		const double w = 2.0 * 3.14159265358979 * p_fc / p_rate;
		const double cs = std::cos(w), sn = std::sin(w);
		const double alpha = sn / 2.0 * std::sqrt(2.0); // S = 1
		const double sa = 2.0 * std::sqrt(A) * alpha;
		set(A * ((A + 1) - (A - 1) * cs + sa), 2 * A * ((A - 1) - (A + 1) * cs), A * ((A + 1) - (A - 1) * cs - sa),
				(A + 1) + (A - 1) * cs + sa, -2 * ((A - 1) + (A + 1) * cs), (A + 1) + (A - 1) * cs - sa);
	}

	void high_shelf(double p_fc, double p_db, double p_rate) {
		const double A = std::pow(10.0, p_db / 40.0);
		const double w = 2.0 * 3.14159265358979 * p_fc / p_rate;
		const double cs = std::cos(w), sn = std::sin(w);
		const double alpha = sn / 2.0 * std::sqrt(2.0);
		const double sa = 2.0 * std::sqrt(A) * alpha;
		set(A * ((A + 1) + (A - 1) * cs + sa), -2 * A * ((A - 1) + (A + 1) * cs), A * ((A + 1) + (A - 1) * cs - sa),
				(A + 1) - (A - 1) * cs + sa, 2 * ((A - 1) - (A + 1) * cs), (A + 1) - (A - 1) * cs - sa);
	}

	void peaking(double p_fc, double p_db, double p_q, double p_rate) {
		const double A = std::pow(10.0, p_db / 40.0);
		const double w = 2.0 * 3.14159265358979 * p_fc / p_rate;
		const double cs = std::cos(w), sn = std::sin(w);
		const double alpha = sn / (2.0 * p_q);
		set(1 + alpha * A, -2 * cs, 1 - alpha * A, 1 + alpha / A, -2 * cs, 1 - alpha / A);
	}
};

// ------------------------------------------------------------
// フィルター（状態変数フィルター。動かしても安定する TPT 形）
// ------------------------------------------------------------
class FilterFx : public Effect {
	float ic1[2] = {}, ic2[2] = {};
	float cur_log_fc = -1.0f;

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const int mode = (int)std::lround(p(0));
		const float rate = (float)p_ctx.rate;
		const float target = std::log(std::clamp(p(1), 20.0f, rate * 0.45f));
		const float reso = p(2);
		const float k = 1.0f / (0.707f + reso * reso * 14.0f); // 1/Q
		const float smooth = follow_coef(0.01, p_ctx.rate);
		if (cur_log_fc < 0.0f) {
			cur_log_fc = target;
		}
		float g = 0, a1 = 0, a2 = 0, a3 = 0;
		for (int i = 0; i < p_frames; ++i) {
			if ((i & 7) == 0) {
				cur_log_fc += (target - cur_log_fc) * std::min(1.0f, smooth * 8.0f);
				g = std::tan(PI_F * std::exp(cur_log_fc) / rate);
				a1 = 1.0f / (1.0f + g * (g + k));
				a2 = g * a1;
				a3 = g * a2;
			}
			float *io[2] = { &p_l[i], &p_r[i] };
			for (int ch = 0; ch < 2; ++ch) {
				const float v0 = *io[ch];
				const float v3 = v0 - ic2[ch];
				const float v1 = a1 * ic1[ch] + a2 * v3;
				const float v2 = ic2[ch] + a2 * ic1[ch] + a3 * v3;
				ic1[ch] = 2.0f * v1 - ic1[ch];
				ic2[ch] = 2.0f * v2 - ic2[ch];
				*io[ch] = mode == 0 ? v2 : (mode == 1 ? v0 - k * v1 - v2 : v1);
			}
		}
	}
};

// ------------------------------------------------------------
// 3 バンド EQ（ローシェルフ 150Hz・ピーキング・ハイシェルフ 6kHz）
// ------------------------------------------------------------
class EqFx : public Effect {
	Biquad bands[3];
	float cached[4] = { 1e9f, 1e9f, 1e9f, 1e9f };
	double cached_rate = 0.0;

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const float v[4] = { p(0), p(1), p(2), p(3) };
		if (p_ctx.rate != cached_rate || !std::equal(v, v + 4, cached)) {
			bands[0].low_shelf(150.0, v[0], p_ctx.rate);
			bands[1].peaking(std::min<double>(v[2], p_ctx.rate * 0.45), v[1], 0.9, p_ctx.rate);
			bands[2].high_shelf(std::min(6000.0, p_ctx.rate * 0.45), v[3], p_ctx.rate);
			std::copy(v, v + 4, cached);
			cached_rate = p_ctx.rate;
		}
		const bool active[3] = { v[0] != 0.0f, v[1] != 0.0f, v[3] != 0.0f };
		for (int b = 0; b < 3; ++b) {
			if (!active[b]) {
				continue;
			}
			for (int i = 0; i < p_frames; ++i) {
				p_l[i] = bands[b].run(p_l[i], 0);
				p_r[i] = bands[b].run(p_r[i], 1);
			}
		}
	}
};

// ------------------------------------------------------------
// ディレイ（テンポ同期・ピンポン・フィードバックにローパス）
// ------------------------------------------------------------
class DelayFx : public Effect {
	std::vector<float> buf_l, buf_r;
	int64_t write = 0;
	float cur_delay = -1.0f;
	float lp_l = 0.0f, lp_r = 0.0f;

public:
	DelayFx(const EffectInfo &p_info, double p_rate) :
			Effect(p_info) {
		const size_t n = (size_t)(std::max(p_rate, 48000.0) * 4.0) + 4;
		buf_l.assign(n, 0.0f);
		buf_r.assign(n, 0.0f);
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const int64_t size = (int64_t)buf_l.size();
		const float target = (float)std::clamp(p(0) * 60.0 / p_ctx.bpm * p_ctx.rate, 1.0, (double)size - 3.0);
		const float fb = p(1);
		const float wet = p(2);
		const bool pingpong = p(3) >= 0.5f;
		const float tone = onepole_coef(std::min<double>(p(4), p_ctx.rate * 0.45), p_ctx.rate);
		const float smooth = follow_coef(0.05, p_ctx.rate);
		if (cur_delay < 0.0f) {
			cur_delay = target;
		}
		for (int i = 0; i < p_frames; ++i) {
			cur_delay += (target - cur_delay) * smooth;
			double rp = (double)write - cur_delay;
			while (rp < 0.0) {
				rp += (double)size;
			}
			const int64_t i0 = (int64_t)rp;
			const int64_t i1 = (i0 + 1) % size;
			const float fr = (float)(rp - (double)i0);
			const float dl = buf_l[i0] + (buf_l[i1] - buf_l[i0]) * fr;
			const float dr = buf_r[i0] + (buf_r[i1] - buf_r[i0]) * fr;
			lp_l += (dl - lp_l) * tone;
			lp_r += (dr - lp_r) * tone;
			if (pingpong) {
				buf_l[write] = (p_l[i] + p_r[i]) * 0.5f + lp_r * fb;
				buf_r[write] = lp_l * fb;
			} else {
				buf_l[write] = p_l[i] + lp_l * fb;
				buf_r[write] = p_r[i] + lp_r * fb;
			}
			p_l[i] += dl * wet;
			p_r[i] += dr * wet;
			write = (write + 1) % size;
		}
	}
};

// ------------------------------------------------------------
// リバーブ（Freeverb）
// ------------------------------------------------------------
class ReverbFx : public Effect {
	static constexpr int NCOMB = 8;
	static constexpr int NALL = 4;
	static constexpr int SPREAD = 23;
	static constexpr int COMB_TUNING[NCOMB] = { 1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617 };
	static constexpr int ALL_TUNING[NALL] = { 556, 441, 341, 225 };

	struct Line {
		std::vector<float> buf;
		int len = 1;
		int idx = 0;
		float store = 0.0f;
	};
	Line comb[2][NCOMB];
	Line all[2][NALL];
	double sized_rate = 0.0;
	float hp_lp = 0.0f;

	void resize_for(double p_rate) {
		const double scale = p_rate / 44100.0;
		for (int ch = 0; ch < 2; ++ch) {
			for (int i = 0; i < NCOMB; ++i) {
				Line &l = comb[ch][i];
				l.len = std::clamp((int)((COMB_TUNING[i] + ch * SPREAD) * scale), 1, (int)l.buf.size());
				l.idx %= l.len;
			}
			for (int i = 0; i < NALL; ++i) {
				Line &l = all[ch][i];
				l.len = std::clamp((int)((ALL_TUNING[i] + ch * SPREAD) * scale), 1, (int)l.buf.size());
				l.idx %= l.len;
			}
		}
		sized_rate = p_rate;
	}

public:
	ReverbFx(const EffectInfo &p_info, double p_rate) :
			Effect(p_info) {
		const double scale = std::max(p_rate, 48000.0) / 44100.0 * 2.0; // 余裕を持って確保
		for (int ch = 0; ch < 2; ++ch) {
			for (int i = 0; i < NCOMB; ++i) {
				comb[ch][i].buf.assign((size_t)((COMB_TUNING[i] + SPREAD) * scale) + 1, 0.0f);
			}
			for (int i = 0; i < NALL; ++i) {
				all[ch][i].buf.assign((size_t)((ALL_TUNING[i] + SPREAD) * scale) + 1, 0.0f);
			}
		}
		resize_for(p_rate);
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		if (p_ctx.rate != sized_rate) {
			resize_for(p_ctx.rate);
		}
		const float feedback = 0.7f + p(0) * 0.28f;
		const float damp1 = p(1) * 0.4f;
		const float damp2 = 1.0f - damp1;
		const float width = p(2);
		const float wet = p(3) * 3.0f;
		const float wet1 = wet * (width * 0.5f + 0.5f);
		const float wet2 = wet * ((1.0f - width) * 0.5f);
		const float hp = onepole_coef(p(4), p_ctx.rate);
		for (int i = 0; i < p_frames; ++i) {
			float in = (p_l[i] + p_r[i]) * 0.015f;
			hp_lp += (in - hp_lp) * hp;
			in -= hp_lp;
			float out[2] = { 0.0f, 0.0f };
			for (int ch = 0; ch < 2; ++ch) {
				for (int c = 0; c < NCOMB; ++c) {
					Line &l = comb[ch][c];
					const float y = l.buf[l.idx];
					l.store = y * damp2 + l.store * damp1;
					l.buf[l.idx] = in + l.store * feedback;
					if (++l.idx >= l.len) {
						l.idx = 0;
					}
					out[ch] += y;
				}
				for (int a = 0; a < NALL; ++a) {
					Line &l = all[ch][a];
					const float b = l.buf[l.idx];
					const float y = b - out[ch];
					l.buf[l.idx] = out[ch] + b * 0.5f;
					if (++l.idx >= l.len) {
						l.idx = 0;
					}
					out[ch] = y;
				}
			}
			p_l[i] += out[0] * wet1 + out[1] * wet2;
			p_r[i] += out[1] * wet1 + out[0] * wet2;
		}
	}
};
constexpr int ReverbFx::COMB_TUNING[];
constexpr int ReverbFx::ALL_TUNING[];

// ------------------------------------------------------------
// コンプレッサー（サイドチェイン入力つき）
// ------------------------------------------------------------
class CompressorFx : public Effect {
	float gr_db = 0.0f; // 現在のゲインリダクション（正の dB）

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const float thr = p(0);
		const float slope = 1.0f - 1.0f / std::max(1.0f, p(1));
		const float att = follow_coef(p(2) * 0.001, p_ctx.rate);
		const float rel = follow_coef(p(3) * 0.001, p_ctx.rate);
		const float makeup = p(4);
		const int sc = (int)std::lround(p(5)); // -1 = 自分の入力、0 = マスター、1.. = インサート
		const float *kl = p_l;
		const float *kr = p_r;
		if (sc >= 0 && sc < p_ctx.track_count && p_ctx.key_l) {
			kl = p_ctx.key_l[sc];
			kr = p_ctx.key_r[sc];
		}
		for (int i = 0; i < p_frames; ++i) {
			const float level = lin_to_db(std::max(std::fabs(kl[i]), std::fabs(kr[i])));
			const float target = level > thr ? (level - thr) * slope : 0.0f;
			gr_db += (target - gr_db) * (target > gr_db ? att : rel);
			const float g = db_to_lin(makeup - gr_db);
			p_l[i] *= g;
			p_r[i] *= g;
		}
	}
};

// ------------------------------------------------------------
// ディストーション（tanh のソフトクリップ＋トーン）
// ------------------------------------------------------------
class DistortionFx : public Effect {
	float lp[2] = {};

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const float drive = db_to_lin(p(0));
		const float tone = onepole_coef(std::min<double>(p(1), p_ctx.rate * 0.45), p_ctx.rate);
		const float out = db_to_lin(p(2));
		const float mix = p(3);
		float *io[2] = { p_l, p_r };
		for (int ch = 0; ch < 2; ++ch) {
			float *x = io[ch];
			for (int i = 0; i < p_frames; ++i) {
				const float d = std::tanh(x[i] * drive);
				lp[ch] += (d - lp[ch]) * tone;
				x[i] = x[i] * (1.0f - mix) + lp[ch] * out * mix;
			}
		}
	}
};

// ------------------------------------------------------------
// リミッター（先読み 1.5ms のピークリミッター）
// ------------------------------------------------------------
class LimiterFx : public Effect {
	static constexpr int RING = 2048;
	float ring_l[RING] = {}, ring_r[RING] = {}, ring_req[RING] = {};
	int write = 0;
	float gain = 1.0f;

public:
	explicit LimiterFx(const EffectInfo &p_info) :
			Effect(p_info) {
		std::fill(ring_req, ring_req + RING, 1.0f);
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const float in_gain = db_to_lin(p(0));
		const float ceil = db_to_lin(p(1));
		const float rel = follow_coef(p(2) * 0.001, p_ctx.rate);
		const int look = std::clamp((int)std::lround(0.0015 * p_ctx.rate), 1, RING - 1);
		const float att = follow_coef(look / 4.0 / p_ctx.rate, p_ctx.rate);
		for (int i = 0; i < p_frames; ++i) {
			const float xl = p_l[i] * in_gain;
			const float xr = p_r[i] * in_gain;
			const float peak = std::max(std::fabs(xl), std::fabs(xr));
			ring_l[write] = xl;
			ring_r[write] = xr;
			ring_req[write] = peak > ceil ? ceil / peak : 1.0f;
			float target = 1.0f;
			for (int k = 0; k <= look; ++k) {
				target = std::min(target, ring_req[(write - k + RING) % RING]);
			}
			gain += (target - gain) * (target < gain ? att : rel);
			const int rd = (write - look + RING) % RING;
			p_l[i] = std::clamp(ring_l[rd] * gain, -ceil, ceil);
			p_r[i] = std::clamp(ring_r[rd] * gain, -ceil, ceil);
			write = (write + 1) % RING;
		}
	}
};

// ------------------------------------------------------------
// 変調ディレイ（コーラス・フランジャー共通）
// ------------------------------------------------------------
struct ModDelayLine {
	std::vector<float> buf;
	int64_t write = 0;

	void init(size_t p_size) { buf.assign(p_size, 0.0f); }
	void push(float p_x) {
		buf[write] = p_x;
		write = (write + 1) % (int64_t)buf.size();
	}
	// p_delay フレーム前（直前に push したものが 0）を線形補間で読む
	float read(double p_delay) const {
		const int64_t size = (int64_t)buf.size();
		double rp = (double)(write - 1) - std::clamp(p_delay, 0.0, (double)size - 3.0);
		while (rp < 0.0) {
			rp += (double)size;
		}
		const int64_t i0 = (int64_t)rp;
		const int64_t i1 = (i0 + 1) % size;
		const float fr = (float)(rp - (double)i0);
		return buf[i0] + (buf[i1] - buf[i0]) * fr;
	}
};

constexpr double TAU = 6.283185307179586;

// コーラス: 声を 2 つずつ（LFO の位相を半周ずらして）重ねる。右は width に応じて位相をずらす
class ChorusFx : public Effect {
	ModDelayLine line[2];
	double phase = 0.0;

public:
	ChorusFx(const EffectInfo &p_info, double p_rate) :
			Effect(p_info) {
		const size_t n = (size_t)(std::max(p_rate, 48000.0) * 0.08) + 4;
		line[0].init(n);
		line[1].init(n);
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const double rate = p_ctx.rate;
		const double inc = p(0) / rate;
		const double depth = p(1) * 0.006 * rate; // 最大 6ms 揺らす
		const double base = p(2) * 0.001 * rate;
		const double width = p(3) * 0.25; // 右の位相のずれ（周期の割合）
		// ずらした声どうし・元の音とは波形がそろわないので、足し算で割ると音量が下がる（実測で -4dB）。
		// パワーが保たれるよう、声は 1/√2 ずつ、元の音とはコサイン／サインの割合で混ぜる
		const float mix = p(4);
		const float dry_g = (float)std::cos(mix * 1.5707963267948966);
		const float wet_g = (float)std::sin(mix * 1.5707963267948966);
		float *io[2] = { p_l, p_r };
		for (int i = 0; i < p_frames; ++i) {
			for (int ch = 0; ch < 2; ++ch) {
				const float x = io[ch][i];
				line[ch].push(x);
				const double ph = phase + (ch == 1 ? width : 0.0);
				const double d1 = base + depth * 0.5 * (1.0 + std::sin(TAU * ph));
				const double d2 = base + depth * 0.5 * (1.0 + std::sin(TAU * (ph + 0.5)));
				const float wet = 0.70710678f * (line[ch].read(d1) + line[ch].read(d2));
				io[ch][i] = x * dry_g + wet * wet_g;
			}
			phase += inc;
			if (phase >= 1.0) {
				phase -= 1.0;
			}
		}
	}
};

// フランジャー: 0.2〜5ms の短いディレイを揺らしてフィードバックする（ジェット音）
class FlangerFx : public Effect {
	ModDelayLine line[2];
	float fb_state[2] = {};
	double phase = 0.0;

public:
	FlangerFx(const EffectInfo &p_info, double p_rate) :
			Effect(p_info) {
		const size_t n = (size_t)(std::max(p_rate, 48000.0) * 0.02) + 4;
		line[0].init(n);
		line[1].init(n);
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const double rate = p_ctx.rate;
		const double inc = p(0) / rate;
		const double min_d = 0.0002 * rate;
		const double range = p(1) * 0.0048 * rate;
		const float fb = p(2);
		const float mix = p(3);
		float *io[2] = { p_l, p_r };
		for (int i = 0; i < p_frames; ++i) {
			for (int ch = 0; ch < 2; ++ch) {
				const float x = io[ch][i];
				const double ph = phase + (ch == 1 ? 0.25 : 0.0);
				const double d = min_d + range * 0.5 * (1.0 + std::sin(TAU * ph));
				line[ch].push(std::clamp(x + fb_state[ch] * fb, -4.0f, 4.0f));
				const float wet = line[ch].read(d);
				fb_state[ch] = wet;
				io[ch][i] = x * (1.0f - mix) + wet * mix;
			}
			phase += inc;
			if (phase >= 1.0) {
				phase -= 1.0;
			}
		}
	}
};

// フェイザー: 1 次オールパスを 4/8/12 段つなぎ、周波数を LFO で 200Hz〜6kHz に動かす
class PhaserFx : public Effect {
	static constexpr int MAX_STAGES = 12;
	float x1[2][MAX_STAGES] = {}, y1[2][MAX_STAGES] = {};
	float last[2] = {};
	double phase = 0.0;

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const double rate = p_ctx.rate;
		const double inc = p(0) / rate;
		const double depth = p(1);
		const float fb = p(2);
		const int stages = 4 * (1 + (int)std::lround(p(3)));
		const float mix = p(4);
		const double fmin = 200.0, fmax = std::min(6000.0, rate * 0.45);
		float *io[2] = { p_l, p_r };
		for (int i = 0; i < p_frames; ++i) {
			for (int ch = 0; ch < 2; ++ch) {
				const double ph = phase + (ch == 1 ? 0.25 : 0.0);
				const double m = 0.5 * (1.0 + std::sin(TAU * ph)) * depth;
				const double f = fmin * std::pow(fmax / fmin, m);
				const double t = std::tan(3.14159265358979 * f / rate);
				const float a = (float)((1.0 - t) / (1.0 + t));
				const float x = io[ch][i];
				float s = x + last[ch] * fb;
				for (int k = 0; k < stages; ++k) {
					const float y = -a * s + x1[ch][k] + a * y1[ch][k];
					x1[ch][k] = s;
					y1[ch][k] = y;
					s = y;
				}
				last[ch] = s;
				io[ch][i] = x * (1.0f - mix) + s * mix;
			}
			phase += inc;
			if (phase >= 1.0) {
				phase -= 1.0;
			}
		}
	}
};

// ビットクラッシャー: 量子化（ビット数）とサンプルレートの間引き（直前の値を保つ）
class BitcrusherFx : public Effect {
	float hold[2] = {};
	double acc = 1.0;

public:
	using Effect::Effect;

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const int bits = std::clamp((int)std::lround(p(0)), 1, 16);
		const float levels = (float)(1 << (bits - 1));
		const double step = std::min(1.0, (double)p(1) / p_ctx.rate);
		const float mix = p(2);
		const float out = db_to_lin(p(3));
		for (int i = 0; i < p_frames; ++i) {
			acc += step;
			if (acc >= 1.0) {
				acc -= 1.0;
				hold[0] = std::round(std::clamp(p_l[i], -1.0f, 1.0f) * levels) / levels;
				hold[1] = std::round(std::clamp(p_r[i], -1.0f, 1.0f) * levels) / levels;
			}
			p_l[i] = (p_l[i] * (1.0f - mix) + hold[0] * mix) * out;
			p_r[i] = (p_r[i] * (1.0f - mix) + hold[1] * mix) * out;
		}
	}
};

// トランスゲート: 曲の拍に合わせて音を刻む。再生中は曲の位置に合わせ、止まっているときは自分で数える
class TranceGateFx : public Effect {
	double free_beats = 0.0;
	float env = 1.0f;

public:
	using Effect::Effect;

	static double cycle_beats(int p_index) {
		static const double BEATS[] = { 1.0, 0.5, 0.25, 0.125, 1.0 / 3.0, 1.0 / 6.0, 0.75 };
		return BEATS[std::clamp(p_index, 0, 6)];
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const double cycle = cycle_beats((int)std::lround(p(0)));
		const double duty = p(1);
		const float coef = follow_coef(p(2) * 0.001, p_ctx.rate);
		const float depth = p(3);
		const double beats_per_frame = p_ctx.bpm / 60.0 / p_ctx.rate;
		const bool synced = p_ctx.playing && p_ctx.ticks_per_frame > 0.0;
		const double start_beats = synced ? p_ctx.tick / (double)p_ctx.ppq : free_beats;
		for (int i = 0; i < p_frames; ++i) {
			const double b = start_beats + (double)i * beats_per_frame;
			double ph = std::fmod(b / cycle, 1.0);
			if (ph < 0.0) {
				ph += 1.0;
			}
			const float target = ph < duty ? 1.0f : 0.0f;
			env += (target - env) * coef;
			const float g = 1.0f - depth * (1.0f - env);
			p_l[i] *= g;
			p_r[i] *= g;
		}
		free_beats = start_beats + (double)p_frames * beats_per_frame;
	}
};

// ------------------------------------------------------------
// ボコーダー: このトラックの音（シンセ）に、別のトラックの声の「口の動き」を移す。
// 声とシンセを同じ帯域に分け、声の帯域ごとの音量でシンセの帯域を動かす。
// シンセの帯域ごとの強さは均してから使う（明るくない音でも言葉が聞き取れるように）ので、
// 出来上がりの音量は主に声で決まる。
// ------------------------------------------------------------
class VocoderFx : public Effect {
	static constexpr int MAX_BANDS = 32;
	static constexpr double LOW_HZ = 100.0;
	static constexpr double HIGH_HZ = 9000.0;

	// 2 次のバンドパスを 2 段（中心の利得 1）。状態は [音の種類][段]。0: 声、1: シンセ左、2: シンセ右
	struct Band {
		float b0 = 0, a1 = 0, a2 = 0; // シンセ
		float vb0 = 0, va1 = 0, va2 = 0; // 声（「声質」の分だけ中心がずれる）
		float z1[3][2] = {}, z2[3][2] = {};
		float env_v = 0.0f, env_c = 0.0f;
		float tilt = 1.0f; // 高い帯域ほど少し持ち上げる（言葉がはっきりする）
		float att = 0, rel = 0, catt = 0, crel = 0;

		static float stage(float p_x, float p_b0, float p_a1, float p_a2, float &r_z1, float &r_z2) {
			const float y = p_b0 * p_x + r_z1;
			r_z1 = r_z2 - p_a1 * y;
			r_z2 = -p_b0 * p_x - p_a2 * y;
			return y;
		}
		float voice(float p_x) {
			return stage(stage(p_x, vb0, va1, va2, z1[0][0], z2[0][0]), vb0, va1, va2, z1[0][1], z2[0][1]);
		}
		float carrier(float p_x, int p_ch) {
			return stage(stage(p_x, b0, a1, a2, z1[p_ch][0], z2[p_ch][0]), b0, a1, a2, z1[p_ch][1], z2[p_ch][1]);
		}
	};

	Band bands[MAX_BANDS];
	int count = 0;
	float set_formant = 0.0f, set_response = 0.0f;
	double set_rate = 0.0;
	float voice_level = 0.0f, carrier_level = 0.0f; // 全体の音量（平均の絶対値）
	float gate = 0.0f;
	bool gate_open = false;
	float low_level = 0.0f, high_level = 0.0f, hiss = 0.0f; // 子音（高い成分ばかりの所）の検出
	float hp1 = 0.0f, hp2 = 0.0f;

	static void bandpass(double p_hz, double p_q, double p_rate, float &r_b0, float &r_a1, float &r_a2) {
		const double w = 2.0 * 3.14159265358979 * std::clamp(p_hz, 20.0, p_rate * 0.45) / p_rate;
		const double alpha = std::sin(w) / (2.0 * p_q);
		r_b0 = (float)(alpha / (1.0 + alpha));
		r_a1 = (float)(-2.0 * std::cos(w) / (1.0 + alpha));
		r_a2 = (float)((1.0 - alpha) / (1.0 + alpha));
	}

	void configure(int p_count, float p_formant, float p_response, double p_rate) {
		if (p_count != count || p_rate != set_rate) {
			for (Band &b : bands) {
				b = Band();
			}
		}
		count = p_count;
		set_formant = p_formant;
		set_response = p_response;
		set_rate = p_rate;
		const double ratio = std::pow(HIGH_HZ / LOW_HZ, 1.0 / (count - 1));
		const double q = std::sqrt(ratio) / (ratio - 1.0) * 0.6436; // 2 段重ねて、隣の帯域と -3dB で交わる
		const double shift = std::pow(2.0, p_formant / 12.0);
		for (int i = 0; i < count; ++i) {
			Band &b = bands[i];
			const double hz = LOW_HZ * std::pow(ratio, i);
			bandpass(hz, q, p_rate, b.b0, b.a1, b.a2);
			bandpass(hz / shift, q, p_rate, b.vb0, b.va1, b.va2);
			// 低い帯域は、波の 1 周期より速く追うと音が濁る
			b.tilt = (float)std::pow(hz / 500.0, 0.2);
			const double cycle = 1.0 / hz;
			b.att = follow_coef(std::max(p_response * 0.00025, cycle), p_rate);
			b.rel = follow_coef(std::max(p_response * 0.001, cycle), p_rate);
			b.catt = follow_coef(std::max(0.01, cycle), p_rate);
			b.crel = follow_coef(0.08, p_rate);
		}
	}

public:
	using Effect::Effect;

	static int band_count(int p_index) {
		static const int COUNTS[] = { 8, 12, 16, 24, 32 };
		return COUNTS[std::clamp(p_index, 0, 4)];
	}

	void process(float *p_l, float *p_r, int p_frames, const ProcessContext &p_ctx) override {
		const int src = (int)std::lround(p(0)); // 0 = なし、1.. = インサート
		if (src <= 0 || src >= p_ctx.track_count || !p_ctx.key_l) {
			return; // 声を選ぶまでは素通し
		}
		const int n = band_count((int)std::lround(p(1)));
		if (n != count || p(2) != set_formant || p(3) != set_response || p_ctx.rate != set_rate) {
			configure(n, p(2), p(3), p_ctx.rate);
		}
		const float consonant = p(4) * 1.5f;
		const float open_at = db_to_lin(p(5));
		const float dry = p(6);
		const float out = db_to_lin(p(7));
		const double rate = p_ctx.rate;
		const float lvl_att = follow_coef(0.005, rate), lvl_rel = follow_coef(0.06, rate);
		const float gate_att = follow_coef(0.004, rate), gate_rel = follow_coef(0.04, rate);
		const float car_coef = follow_coef(0.03, rate);
		const float hp = onepole_coef(4500.0, rate);
		const float hiss_coef = follow_coef(0.006, rate);
		const float *kl = p_ctx.key_l[src];
		const float *kr = p_ctx.key_r[src];
		const float per_band = 1.0f / std::sqrt((float)n);
		for (int i = 0; i < p_frames; ++i) {
			const float v = 0.5f * (kl[i] + kr[i]);
			const float av = std::fabs(v);
			voice_level += (av - voice_level) * (av > voice_level ? lvl_att : lvl_rel);
			// ゲート: 開いた後は、6dB 下がるまで閉じない
			gate_open = voice_level > (gate_open ? open_at * 0.5f : open_at);
			gate += ((gate_open ? 1.0f : 0.0f) - gate) * (gate_open ? gate_att : gate_rel);

			const float cl = p_l[i], cr = p_r[i];
			const float ac = 0.5f * (std::fabs(cl) + std::fabs(cr));
			carrier_level += (ac - carrier_level) * car_coef;
			const float floor_c = 0.4f * carrier_level * per_band + 1e-6f;
			float sl = 0.0f, sr = 0.0f;
			for (int b = 0; b < n; ++b) {
				Band &bd = bands[b];
				const float ev = std::fabs(bd.voice(v));
				bd.env_v += (ev - bd.env_v) * (ev > bd.env_v ? bd.att : bd.rel);
				const float bl = bd.carrier(cl, 1), br = bd.carrier(cr, 2);
				const float ec = 0.5f * (std::fabs(bl) + std::fabs(br));
				bd.env_c += (ec - bd.env_c) * (ec > bd.env_c ? bd.catt : bd.crel);
				// 鳴り始めは平均が追いつかないので、今の大きさも見る（プツッと跳ね上がらないように）
				const float g = bd.tilt * bd.env_v / std::max({ floor_c, bd.env_c, ec * 0.6f });
				sl += bl * g;
				sr += br * g;
			}
			// シンセが消えていくときは、一緒に消える
			const float follow = 1.2f * carrier_level / (carrier_level + 0.02f);

			// 子音: 高い成分が勝っている所だけ、声の高い成分をそのまま足す
			hp1 += (v - hp1) * hp;
			const float h1 = v - hp1;
			hp2 += (h1 - hp2) * hp;
			const float high = h1 - hp2;
			low_level += (std::fabs(hp1) - low_level) * hiss_coef;
			high_level += (std::fabs(high) - high_level) * hiss_coef;
			const float target = std::clamp(high_level / (low_level + 1e-6f) * 2.0f - 0.6f, 0.0f, 1.0f);
			hiss += (target - hiss) * hiss_coef;
			const float cons = high * hiss * consonant * std::min(1.0f, carrier_level * 50.0f);

			p_l[i] = (sl * follow + cons) * gate * out + kl[i] * dry;
			p_r[i] = (sr * follow + cons) * gate * out + kr[i] * dry;
		}
	}
};

} // namespace

const std::vector<EffectInfo> &effect_catalog() {
	static const std::vector<EffectInfo> catalog = build_catalog();
	return catalog;
}

const EffectInfo *find_effect_info(const std::string &p_type) {
	for (const EffectInfo &e : effect_catalog()) {
		if (e.type == p_type) {
			return &e;
		}
	}
	return nullptr;
}

Effect::Effect(const EffectInfo &p_info) :
		info_ptr(&p_info) {
	for (int i = 0; i < MAX_PARAMS; ++i) {
		params[i].store(i < (int)p_info.params.size() ? p_info.params[i].def : 0.0f);
	}
}

int Effect::param_index(const std::string &p_name) const {
	const auto &ps = info_ptr->params;
	for (int i = 0; i < (int)ps.size(); ++i) {
		if (ps[i].name == p_name) {
			return i;
		}
	}
	return -1;
}

void Effect::set_param(int p_index, float p_value) {
	const auto &ps = info_ptr->params;
	if (p_index < 0 || p_index >= (int)ps.size() || p_index >= MAX_PARAMS) {
		return;
	}
	const ParamInfo &pi = ps[p_index];
	float v = std::clamp(p_value, pi.min, pi.max);
	if (pi.steps > 1) {
		const float step = (pi.max - pi.min) / (float)(pi.steps - 1);
		v = pi.min + std::round((v - pi.min) / step) * step;
	}
	params[p_index].store(v, std::memory_order_relaxed);
}

EffectPtr create_effect(const std::string &p_type, double p_rate) {
	const EffectInfo *info = find_effect_info(p_type);
	if (!info) {
		return nullptr;
	}
	if (p_type == "filter") {
		return std::make_shared<FilterFx>(*info);
	}
	if (p_type == "eq") {
		return std::make_shared<EqFx>(*info);
	}
	if (p_type == "delay") {
		return std::make_shared<DelayFx>(*info, p_rate);
	}
	if (p_type == "reverb") {
		return std::make_shared<ReverbFx>(*info, p_rate);
	}
	if (p_type == "compressor") {
		return std::make_shared<CompressorFx>(*info);
	}
	if (p_type == "distortion") {
		return std::make_shared<DistortionFx>(*info);
	}
	if (p_type == "chorus") {
		return std::make_shared<ChorusFx>(*info, p_rate);
	}
	if (p_type == "flanger") {
		return std::make_shared<FlangerFx>(*info, p_rate);
	}
	if (p_type == "phaser") {
		return std::make_shared<PhaserFx>(*info);
	}
	if (p_type == "bitcrusher") {
		return std::make_shared<BitcrusherFx>(*info);
	}
	if (p_type == "trancegate") {
		return std::make_shared<TranceGateFx>(*info);
	}
	if (p_type == "vocoder") {
		return std::make_shared<VocoderFx>(*info);
	}
	if (p_type == "limiter") {
		return std::make_shared<LimiterFx>(*info);
	}
	return nullptr;
}

} // namespace sfx
