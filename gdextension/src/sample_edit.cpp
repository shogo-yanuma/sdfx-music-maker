#include "sample_edit.h"

#include <algorithm>
#include <cmath>

namespace sfx {

SamplePtr make_edited_sample(const SampleData &p_src, const SampleEdit &p_edit) {
	auto out = std::make_shared<SampleData>();
	out->rate = p_src.rate;
	out->root_key = p_src.root_key;
	out->one_shot = p_src.one_shot;
	out->release_sec = p_src.release_sec;
	const int64_t n = p_src.frames();
	if (n == 0) {
		return out;
	}
	const double s = std::clamp(std::min(p_edit.start, p_edit.end), 0.0, 1.0);
	const double e = std::clamp(std::max(p_edit.start, p_edit.end), 0.0, 1.0);
	const int64_t from = std::clamp<int64_t>((int64_t)std::llround(s * (double)n), 0, n);
	const int64_t to = std::clamp<int64_t>((int64_t)std::llround(e * (double)n), from, n);
	const int64_t len = std::max<int64_t>(1, to - from);
	const bool stereo = !p_src.right.empty();
	out->left.resize((size_t)len);
	if (stereo) {
		out->right.resize((size_t)len);
	}
	for (int64_t i = 0; i < len; ++i) {
		const int64_t si = std::min(n - 1, p_edit.reverse ? to - 1 - i : from + i);
		out->left[(size_t)i] = p_src.left[(size_t)si] * p_edit.gain;
		if (stereo) {
			out->right[(size_t)i] = p_src.right[(size_t)si] * p_edit.gain;
		}
	}
	// フェード（最低 1ms。切り口のプチノイズ防止）
	const int64_t min_fade = std::max<int64_t>(1, (int64_t)(0.001 * p_src.rate));
	const int64_t fin = std::min(len, std::max(min_fade, (int64_t)(p_edit.fade_in_sec * p_src.rate)));
	const int64_t fout = std::min(len, std::max(min_fade, (int64_t)(p_edit.fade_out_sec * p_src.rate)));
	for (int64_t i = 0; i < fin; ++i) {
		const float g = (float)i / (float)fin;
		out->left[(size_t)i] *= g;
		if (stereo) {
			out->right[(size_t)i] *= g;
		}
	}
	for (int64_t i = 0; i < fout; ++i) {
		const float g = (float)i / (float)fout;
		const size_t k = (size_t)(len - 1 - i);
		out->left[k] *= g;
		if (stereo) {
			out->right[k] *= g;
		}
	}
	return out;
}

std::vector<float> waveform_peaks(const SampleData &p_src, double p_from, double p_to, int p_buckets) {
	std::vector<float> out;
	const int64_t n = p_src.frames();
	if (n == 0 || p_buckets <= 0) {
		return out;
	}
	out.resize((size_t)p_buckets * 2, 0.0f);
	const double a = std::clamp(p_from, 0.0, 1.0) * (double)n;
	const double b = std::clamp(p_to, 0.0, 1.0) * (double)n;
	const bool stereo = !p_src.right.empty();
	for (int k = 0; k < p_buckets; ++k) {
		const int64_t i0 = (int64_t)(a + (b - a) * k / p_buckets);
		const int64_t i1 = std::max(i0 + 1, (int64_t)(a + (b - a) * (k + 1) / p_buckets));
		float lo = 0.0f, hi = 0.0f;
		// 長いファイルでも重くならないよう、1 区間あたり最大 2048 点を見る
		const int64_t step = std::max<int64_t>(1, (i1 - i0) / 2048);
		for (int64_t i = i0; i < i1 && i < n; i += step) {
			const float v = stereo ? 0.5f * (p_src.left[(size_t)i] + p_src.right[(size_t)i]) : p_src.left[(size_t)i];
			lo = std::min(lo, v);
			hi = std::max(hi, v);
		}
		out[(size_t)k * 2] = lo;
		out[(size_t)k * 2 + 1] = hi;
	}
	return out;
}

std::vector<double> detect_onsets(const SampleData &p_src, double p_sensitivity) {
	std::vector<double> out;
	const int64_t n = p_src.frames();
	if (n == 0) {
		return out;
	}
	const int hop = std::max(64, (int)(p_src.rate * 0.005)); // 5ms ごとの音量
	const bool stereo = !p_src.right.empty();
	std::vector<float> env;
	float peak = 0.0f;
	for (int64_t i = 0; i < n; i += hop) {
		double s = 0.0;
		const int64_t end = std::min(n, i + hop);
		for (int64_t k = i; k < end; ++k) {
			const float v = stereo ? 0.5f * (p_src.left[(size_t)k] + p_src.right[(size_t)k]) : p_src.left[(size_t)k];
			s += (double)v * v;
		}
		const float rms = (float)std::sqrt(s / (double)std::max<int64_t>(1, end - i));
		env.push_back(rms);
		peak = std::max(peak, rms);
	}
	if (peak <= 1e-6f) {
		return out;
	}
	const double sens = std::clamp(p_sensitivity, 0.0, 1.0);
	const float floor_level = peak * (float)(0.12 - 0.1 * sens); // これより小さい音は無視
	const float ratio = (float)(2.2 - 1.2 * sens); // 直前の何倍に上がったら立ち上がり
	const int min_gap = (int)std::lround(0.09 / ((double)hop / p_src.rate)); // 90ms より近い立ち上がりはまとめる
	float slow = 0.0f; // ゆっくり追いかける音量（直前の音の大きさの目安）
	int last = -min_gap;
	bool quiet = true;
	for (int k = 0; k < (int)env.size(); ++k) {
		const float v = env[(size_t)k];
		const bool rising = v > floor_level && (v > slow * ratio || (quiet && v > floor_level * 2.0f));
		if (rising && k - last >= min_gap) {
			out.push_back((double)k * hop / (double)n);
			last = k;
		}
		quiet = v < floor_level;
		slow += (v - slow) * 0.15f;
	}
	return out;
}

} // namespace sfx
