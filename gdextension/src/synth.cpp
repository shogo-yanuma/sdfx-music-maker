#include "synth.h"

#include <algorithm>
#include <cmath>

namespace sfx {

namespace {

constexpr double PI = 3.14159265358979;
constexpr float LFO_BEATS[] = { 4.0f, 2.0f, 1.0f, 0.5f, 0.25f, 0.125f, 2.0f / 3.0f, 1.0f / 3.0f, 1.0f / 6.0f };

enum Wave { W_SAW, W_SQUARE, W_TRIANGLE, W_SINE, W_NOISE };

ParamInfo P(const char *p_name, const char *p_label, const char *p_group, float p_min, float p_max, float p_def,
		const char *p_unit, int p_steps = 0, bool p_log = false) {
	ParamInfo pi;
	pi.name = p_name;
	pi.label = p_label;
	pi.group = p_group;
	pi.min = p_min;
	pi.max = p_max;
	pi.def = p_def;
	pi.unit = p_unit;
	pi.steps = p_steps;
	pi.log = p_log;
	return pi;
}

ParamInfo C(const char *p_name, const char *p_label, const char *p_group, float p_def, std::vector<std::string> p_choices) {
	ParamInfo pi;
	pi.name = p_name;
	pi.label = p_label;
	pi.group = p_group;
	pi.min = 0.0f;
	pi.steps = (int)p_choices.size();
	pi.max = (float)(pi.steps - 1);
	pi.def = p_def;
	pi.choices = std::move(p_choices);
	return pi;
}

std::vector<ParamInfo> build_params() {
	const std::vector<std::string> waves = { "ノコギリ", "矩形", "三角", "サイン", "ノイズ" };
	std::vector<ParamInfo> v;
	const char *groups[3] = { "オシレーター1", "オシレーター2", "オシレーター3" };
	for (int o = 0; o < 3; ++o) {
		const std::string n = "osc" + std::to_string(o + 1) + "_";
		// 一時の文字列は式の終わりまで生きていて、P() / C() は中で std::string に写す
		auto name = [&](const char *p_suffix) { return n + p_suffix; };
		v.push_back(C(name("wave").c_str(), "波形", groups[o], 0.0f, waves));
		v.push_back(P(name("octave").c_str(), "オクターブ", groups[o], -2.0f, 2.0f, 0.0f, "oct", 5));
		v.push_back(P(name("semi").c_str(), "半音", groups[o], -12.0f, 12.0f, 0.0f, "半音", 25));
		v.push_back(P(name("fine").c_str(), "微調整", groups[o], -100.0f, 100.0f, 0.0f, "cent"));
		v.push_back(P(name("level").c_str(), "音量", groups[o], 0.0f, 1.0f, o == 0 ? 0.8f : 0.0f, ""));
		v.push_back(P(name("unison").c_str(), "ユニゾン", groups[o], 1.0f, 7.0f, 1.0f, "声", 7));
		v.push_back(P(name("detune").c_str(), "デチューン", groups[o], 0.0f, 1.0f, 0.3f, ""));
		v.push_back(P(name("pan").c_str(), "パン", groups[o], -1.0f, 1.0f, 0.0f, "パン"));
		v.push_back(P(name("phase").c_str(), "位相", groups[o], 0.0f, 360.0f, 0.0f, "°"));
		if (o == 2) {
			v.push_back(C("osc3_mode", "使い方", groups[o], 0.0f, { "ふつう", "1・2 を揺らす（AM）" }));
		}
	}
	v.push_back(P("sub_level", "サブ", "全体", 0.0f, 1.0f, 0.0f, ""));
	v.push_back(P("spread", "ステレオ幅", "全体", 0.0f, 1.0f, 0.7f, ""));
	v.push_back(C("filter_mode", "種類", "フィルター", 0.0f, { "ローパス", "ハイパス", "バンドパス", "ローパス 24dB" }));
	v.push_back(P("cutoff", "周波数", "フィルター", 20.0f, 20000.0f, 12000.0f, "Hz", 0, true));
	v.push_back(P("resonance", "レゾナンス", "フィルター", 0.0f, 1.0f, 0.1f, ""));
	v.push_back(P("filter_env", "EG の量", "フィルター", -6.0f, 6.0f, 0.0f, "oct"));
	v.push_back(P("fenv_attack", "アタック", "フィルター EG", 0.1f, 5000.0f, 1.0f, "ms", 0, true));
	v.push_back(P("fenv_decay", "ディケイ", "フィルター EG", 1.0f, 5000.0f, 300.0f, "ms", 0, true));
	v.push_back(P("fenv_sustain", "サステイン", "フィルター EG", 0.0f, 1.0f, 0.0f, ""));
	v.push_back(P("fenv_release", "リリース", "フィルター EG", 1.0f, 5000.0f, 200.0f, "ms", 0, true));
	v.push_back(P("amp_attack", "アタック", "アンプ EG", 0.1f, 5000.0f, 2.0f, "ms", 0, true));
	v.push_back(P("amp_decay", "ディケイ", "アンプ EG", 1.0f, 5000.0f, 300.0f, "ms", 0, true));
	v.push_back(P("amp_sustain", "サステイン", "アンプ EG", 0.0f, 1.0f, 0.8f, ""));
	v.push_back(P("amp_release", "リリース", "アンプ EG", 1.0f, 5000.0f, 150.0f, "ms", 0, true));
	v.push_back(C("lfo_wave", "波形", "LFO", 0.0f, { "サイン", "三角", "ノコギリ", "矩形" }));
	v.push_back(C("lfo_rate", "速さ", "LFO", 3.0f, { "1/1", "1/2", "1/4", "1/8", "1/16", "1/32", "1/4T", "1/8T", "1/16T" }));
	v.push_back(P("lfo_cutoff", "→ 周波数", "LFO", -6.0f, 6.0f, 0.0f, "oct"));
	v.push_back(P("lfo_pitch", "→ 音程", "LFO", 0.0f, 12.0f, 0.0f, "半音"));
	v.push_back(P("lfo_volume", "→ 音量", "LFO", 0.0f, 1.0f, 0.0f, ""));
	v.push_back(C("lfo_retrig", "ノートごと", "LFO", 0.0f, { "拍に合わせる", "ノートの頭から" }));
	v.push_back(C("mono", "発音", "全体", 0.0f, { "ポリ", "モノ" }));
	v.push_back(P("glide", "グライド", "全体", 0.0f, 1000.0f, 0.0f, "ms"));
	v.push_back(P("volume", "音量", "全体", 0.0f, 1.0f, 0.7f, ""));
	v.push_back(C("phase_mode", "位相", "全体", 0.0f, { "ばらばら", "そろえる" }));
	return v;
}

inline double poly_blep(double t, double dt) {
	if (t < dt) {
		t /= dt;
		return t + t - t * t - 1.0;
	}
	if (t > 1.0 - dt) {
		t = (t - 1.0) / dt;
		return t * t + t + t + 1.0;
	}
	return 0.0;
}

inline float next_noise(uint32_t &r_state) {
	r_state ^= r_state << 13;
	r_state ^= r_state >> 17;
	r_state ^= r_state << 5;
	return (float)((double)r_state / 4294967295.0 * 2.0 - 1.0);
}

inline float osc(int p_wave, double t, double dt, uint32_t &r_rng) {
	switch (p_wave) {
		case W_SAW:
			return (float)(2.0 * t - 1.0 - poly_blep(t, dt));
		case W_SQUARE: {
			double v = t < 0.5 ? 1.0 : -1.0;
			v += poly_blep(t, dt);
			double t2 = t + 0.5;
			if (t2 >= 1.0) {
				t2 -= 1.0;
			}
			v -= poly_blep(t2, dt);
			return (float)v;
		}
		case W_TRIANGLE:
			return (float)(1.0 - 4.0 * std::fabs(t - 0.5));
		case W_SINE:
			return (float)std::sin(2.0 * PI * t);
		default:
			return next_noise(r_rng);
	}
}

inline float lfo_wave(int p_wave, double t) {
	switch (p_wave) {
		case 0:
			return (float)std::sin(2.0 * PI * t);
		case 1:
			return (float)(1.0 - 4.0 * std::fabs(t - 0.5));
		case 2:
			return (float)(1.0 - 2.0 * t); // 下りのノコギリ（ワブルでよく使う形）
		default:
			return t < 0.5 ? 1.0f : -1.0f;
	}
}

inline double frac(double x) {
	return x - std::floor(x);
}

inline double key_to_hz(double p_key) {
	return 440.0 * std::pow(2.0, (p_key - 69.0) / 12.0);
}

// 時間（ms）で目標の 1/1000 まで近づく係数
inline float exp_coef(float p_ms, double p_rate) {
	return (float)std::exp(-6.9 / (std::max(0.1f, p_ms) * 0.001 * p_rate));
}

} // namespace

const std::vector<ParamInfo> &synth_params() {
	static const std::vector<ParamInfo> params = build_params();
	return params;
}

int synth_param_index(const std::string &p_name) {
	const auto &ps = synth_params();
	for (int i = 0; i < (int)ps.size(); ++i) {
		if (ps[i].name == p_name) {
			return i;
		}
	}
	return -1;
}

SynthPatch::SynthPatch() {
	const auto &ps = synth_params();
	for (int i = 0; i < SP_COUNT; ++i) {
		params[i].store(i < (int)ps.size() ? ps[i].def : 0.0f);
	}
}

void SynthPatch::set_param(int p_index, float p_value) {
	const auto &ps = synth_params();
	if (p_index < 0 || p_index >= SP_COUNT || p_index >= (int)ps.size()) {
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

void SynthVoice::note_on(const SynthPatch &p_patch, int p_key, double p_rate, uint32_t p_seed, bool p_legato) {
	key_target = (double)p_key;
	if (p_legato && !finished) {
		released = false;
		return; // 音程だけグライドで移る
	}
	const bool was_silent = finished;
	key_cur = key_target;
	released = false;
	finished = false;
	amp.stage = 1;
	fenv.stage = 1;
	if (was_silent) {
		amp.level = 0.0f;
		fenv.level = 0.0f;
		for (auto &st : ic1) {
			st[0] = st[1] = 0.0f;
		}
		for (auto &st : ic2) {
			st[0] = st[1] = 0.0f;
		}
	}
	rng = p_seed ? p_seed : 0x12345678u;
	// ふつうはユニゾンの位相をばらす（そろっているとスーパーソウが太くならない）。
	// 「そろえる」では毎回同じ位置から鳴らす（アタックがそろう。オシレーターの「位相」をずらして重ね方を変えられる）
	const bool aligned = p_patch.get(SP_PHASE_MODE) >= 0.5f;
	for (int o = 0; o < OSCS; ++o) {
		const double start = (double)p_patch.get(SP_OSC1_PHASE + o * OSC_PARAMS) / 360.0;
		for (int u = 0; u < MAX_UNISON; ++u) {
			phase[o][u] = aligned ? frac(start) : (double)(next_noise(rng) * 0.5f + 0.5f);
		}
	}
	sub_phase = 0.0;
	lfo_phase = 0.0;
	frames_played = 0;
	(void)p_rate;
}

float SynthVoice::run_env(Env &e, bool p_released, float p_a_inc, float p_d_coef, float p_s, float p_r_coef, double) {
	if (p_released && e.stage != 0 && e.stage != 3) {
		e.stage = 3;
	}
	switch (e.stage) {
		case 1:
			e.level += p_a_inc;
			if (e.level >= 1.0f) {
				e.level = 1.0f;
				e.stage = 2;
			}
			break;
		case 2:
			e.level = p_s + (e.level - p_s) * p_d_coef;
			break;
		case 3:
			e.level *= p_r_coef;
			if (e.level < 1e-4f) {
				e.level = 0.0f;
				e.stage = 0;
			}
			break;
		default:
			break;
	}
	return e.level;
}

void SynthVoice::render(const SynthPatch &P_, float *p_out_l, float *p_out_r, int p_from, int p_to,
		float p_gain_l, float p_gain_r, const SynthContext &c) {
	if (finished) {
		return;
	}
	const double sr = c.rate;
	auto g = [&](int i) { return P_.get(i); };

	// ブロックごとに 1 回だけ読む値
	int wave[OSCS], unison[OSCS];
	float level[OSCS], detune[OSCS], offset[OSCS], opan[OSCS];
	for (int o = 0; o < OSCS; ++o) {
		const int b = SP_OSC1_WAVE + o * OSC_PARAMS;
		wave[o] = (int)std::lround(g(b));
		offset[o] = g(b + 1) * 12.0f + g(b + 2) + g(b + 3) * 0.01f;
		level[o] = g(b + 4);
		unison[o] = std::clamp((int)std::lround(g(b + 5)), 1, MAX_UNISON);
		detune[o] = g(b + 6) * 0.6f; // 最大 ±60 セント
		opan[o] = g(b + 7);
	}
	// AM: オシレーター 3 は聞こえず、1・2 の音量を揺らす（深さは 3 の音量）
	const bool am = g(SP_OSC3_MODE) >= 0.5f && level[2] > 0.0f;
	const float am_depth = level[2];
	const float sub = g(SP_SUB_LEVEL);
	const float spread = g(SP_SPREAD);
	const int fmode = (int)std::lround(g(SP_FILTER_MODE));
	const float cutoff = g(SP_CUTOFF);
	const float k = 1.0f / (0.707f + g(SP_RESONANCE) * g(SP_RESONANCE) * 14.0f);
	const float fenv_amt = g(SP_FILTER_ENV);
	const float fa = 1.0f / (float)(std::max(0.1f, g(SP_FENV_ATTACK)) * 0.001 * sr);
	const float fd = exp_coef(g(SP_FENV_DECAY), sr);
	const float fs = g(SP_FENV_SUSTAIN);
	const float fr = exp_coef(g(SP_FENV_RELEASE), sr);
	const float aa = 1.0f / (float)(std::max(0.1f, g(SP_AMP_ATTACK)) * 0.001 * sr);
	const float ad = exp_coef(g(SP_AMP_DECAY), sr);
	const float as = g(SP_AMP_SUSTAIN);
	const float ar = exp_coef(g(SP_AMP_RELEASE), sr);
	const int lwave = (int)std::lround(g(SP_LFO_WAVE));
	const double lbeats = LFO_BEATS[std::clamp((int)std::lround(g(SP_LFO_RATE)), 0, 8)];
	const float lcut = g(SP_LFO_CUTOFF);
	const float lpitch = g(SP_LFO_PITCH);
	const float lvol = g(SP_LFO_VOLUME);
	const bool retrig = g(SP_LFO_RETRIG) >= 0.5f;
	const float glide_ms = g(SP_GLIDE);
	const float glide = glide_ms > 0.5f ? 1.0f - exp_coef(glide_ms, sr) : 1.0f;
	const float volume = g(SP_VOLUME);
	const double beats_per_frame = c.bpm / 60.0 / sr;
	const float nyq = (float)(sr * 0.45);
	const bool use_lfo = lcut != 0.0f || lpitch != 0.0f || lvol != 0.0f;

	double dt[OSCS][MAX_UNISON] = {};
	float pan_l[OSCS][MAX_UNISON], pan_r[OSCS][MAX_UNISON], norm[OSCS];
	for (int o = 0; o < OSCS; ++o) {
		norm[o] = (o == 2 && am ? 1.0f : level[o]) / std::sqrt((float)unison[o]);
		for (int u = 0; u < unison[o]; ++u) {
			const float pos = unison[o] > 1 ? (float)u / (float)(unison[o] - 1) * 2.0f - 1.0f : 0.0f;
			const float pan = std::clamp(opan[o] + pos * spread, -1.0f, 1.0f);
			pan_l[o][u] = std::min(1.0f, 1.0f - pan);
			pan_r[o][u] = std::min(1.0f, 1.0f + pan);
		}
	}
	double sub_dt = 0.0;
	float fg = 0, fa1 = 0, fa2 = 0, fa3 = 0;
	// ローパス 24dB の 1 段目はレゾナンスなし（バターワース）。2 段とも共振させると山が掛け算になり、音量が 10 倍以上に跳ねる
	constexpr float K_FLAT = 1.41421356f;
	float fb1 = 0, fb2 = 0, fb3 = 0;
	float lfo = 0.0f;

	for (int i = p_from; i < p_to; ++i) {
		key_cur += (key_target - key_cur) * glide;
		if (use_lfo) {
			double lph;
			if (retrig) {
				lph = frac((double)frames_played * beats_per_frame / lbeats);
			} else if (c.playing) {
				lph = frac((c.block_tick + (double)i * c.ticks_per_frame) / c.ppq / lbeats);
			} else {
				lph = frac((c.free_beats + (double)i * beats_per_frame) / lbeats);
			}
			lfo = lfo_wave(lwave, lph);
		}
		// 音程は 16 サンプルごとに計算し直す
		if (((i - p_from) & 15) == 0) {
			const double key = key_cur + lfo * lpitch + bend;
			for (int o = 0; o < OSCS; ++o) {
				if (level[o] <= 0.0f) {
					continue;
				}
				for (int u = 0; u < unison[o]; ++u) {
					const float pos = unison[o] > 1 ? (float)u / (float)(unison[o] - 1) * 2.0f - 1.0f : 0.0f;
					dt[o][u] = std::min(0.49, key_to_hz(key + offset[o] + pos * detune[o]) / sr);
				}
			}
			sub_dt = key_to_hz(key + offset[0] - 12.0) / sr;
		}

		float l = 0.0f, r = 0.0f;
		float mod = 0.0f; // AM のときのオシレーター 3（-1..1 くらい）
		for (int o = 0; o < OSCS; ++o) {
			if (level[o] <= 0.0f) {
				continue;
			}
			const bool to_mod = o == 2 && am;
			for (int u = 0; u < unison[o]; ++u) {
				const float s = osc(wave[o], phase[o][u], dt[o][u], rng) * norm[o];
				phase[o][u] += dt[o][u];
				if (phase[o][u] >= 1.0) {
					phase[o][u] -= 1.0;
				}
				if (to_mod) {
					mod += s;
				} else {
					l += s * pan_l[o][u];
					r += s * pan_r[o][u];
				}
			}
		}
		if (am) {
			const float m = 1.0f - am_depth * 0.5f * (1.0f - std::clamp(mod / std::sqrt((float)unison[2]), -1.0f, 1.0f));
			l *= m;
			r *= m;
		}
		if (sub > 0.0f) {
			const float s = (float)std::sin(2.0 * PI * sub_phase) * sub;
			sub_phase = frac(sub_phase + sub_dt);
			l += s;
			r += s;
		}

		// フィルター（係数は 8 サンプルごと）
		const float fe = run_env(fenv, released, fa, fd, fs, fr, sr);
		if (((i - p_from) & 7) == 0) {
			const float fc = std::clamp(cutoff * std::exp2(fenv_amt * fe + lcut * lfo), 20.0f, nyq);
			fg = (float)std::tan(PI * fc / sr);
			fa1 = 1.0f / (1.0f + fg * (fg + k));
			fa2 = fg * fa1;
			fa3 = fg * fa2;
			fb1 = 1.0f / (1.0f + fg * (fg + K_FLAT));
			fb2 = fg * fb1;
			fb3 = fg * fb2;
		}
		const int stages = fmode == 3 ? 2 : 1;
		float io[2] = { l, r };
		for (int st = 0; st < stages; ++st) {
			const bool flat = stages == 2 && st == 0;
			const float c1 = flat ? fb1 : fa1, c2 = flat ? fb2 : fa2, c3 = flat ? fb3 : fa3;
			for (int ch = 0; ch < 2; ++ch) {
				const float v0 = io[ch];
				const float v3 = v0 - ic2[st][ch];
				const float v1 = c1 * ic1[st][ch] + c2 * v3;
				const float v2 = ic2[st][ch] + c2 * ic1[st][ch] + c3 * v3;
				ic1[st][ch] = 2.0f * v1 - ic1[st][ch];
				ic2[st][ch] = 2.0f * v2 - ic2[st][ch];
				io[ch] = (fmode == 0 || fmode == 3) ? v2 : (fmode == 1 ? v0 - k * v1 - v2 : v1);
			}
		}
		// 強いレゾナンスの山だけを丸める（振幅 1 までは素通し、最大 2）
		for (int ch = 0; ch < 2; ++ch) {
			const float ax = std::fabs(io[ch]);
			if (ax > 1.0f) {
				io[ch] = std::copysign(2.0f - 1.0f / ax, io[ch]);
			}
		}

		const float a = run_env(amp, released, aa, ad, as, ar, sr);
		if (amp.stage == 0) {
			finished = true;
			break;
		}
		const float trem = 1.0f - lvol * 0.5f * (1.0f + lfo);
		const float gain = a * volume * trem;
		p_out_l[i] += io[0] * gain * p_gain_l;
		p_out_r[i] += io[1] * gain * p_gain_r;
		++frames_played;
	}
}

} // namespace sfx
