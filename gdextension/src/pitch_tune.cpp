#include "pitch_tune.h"

#include <algorithm>
#include <cmath>

namespace sfx {

namespace {

constexpr double MIN_HZ = 65.0;
constexpr double MAX_HZ = 1000.0;
constexpr double HOP_SEC = 0.005;
constexpr double WINDOW_SEC = 0.025;
constexpr float YIN_THRESHOLD = 0.15f; // これより周期性が高ければ音程ありとみなす（最初の谷）
constexpr float YIN_LIMIT = 0.30f; // 最初の谷が見つからないとき、一番深い谷をここまで許す
constexpr double EDGE_SEC = 0.004; // 音程のある所・無い所の境目のクロスフェード

double note_to_hz(double p_note) {
	return 440.0 * std::pow(2.0, (p_note - 69.0) / 12.0);
}

double hz_to_note(double p_hz) {
	return 69.0 + 12.0 * std::log2(p_hz / 440.0);
}

float at(const std::vector<float> &v, int64_t i) {
	return i >= 0 && i < (int64_t)v.size() ? v[(size_t)i] : 0.0f;
}

// 小数の位置の値（4 点 3 次補間）
float read_cubic(const std::vector<float> &v, double p_pos) {
	const int64_t i = (int64_t)std::floor(p_pos);
	const float t = (float)(p_pos - (double)i);
	const float a = at(v, i - 1), b = at(v, i), c = at(v, i + 1), d = at(v, i + 2);
	const float c1 = 0.5f * (c - a);
	const float c2 = a - 2.5f * b + 2.0f * c - 0.5f * d;
	const float c3 = 0.5f * (d - a) + 1.5f * (b - c);
	return ((c3 * t + c2) * t + c1) * t + b;
}

// 谷（山）の位置を放物線で小数まで求める。戻り値は中央からのずれ（-0.5..0.5）
double parabolic(double p_l, double p_c, double p_r) {
	const double den = p_l - 2.0 * p_c + p_r;
	return std::abs(den) < 1e-12 ? 0.0 : std::clamp(0.5 * (p_l - p_r) / den, -0.5, 0.5);
}

std::vector<float> to_mono(const SampleData &p_src) {
	std::vector<float> m = p_src.left;
	for (size_t i = 0; i < m.size() && i < p_src.right.size(); ++i) {
		m[i] = 0.5f * (m[i] + p_src.right[i]);
	}
	return m;
}

// p_factor 個ずつ平均して間引く（音程の粗い検出用。高い成分は要らない）
std::vector<float> decimate(const std::vector<float> &p_in, int p_factor) {
	std::vector<float> out(p_in.size() / (size_t)p_factor);
	for (size_t i = 0; i < out.size(); ++i) {
		float s = 0.0f;
		for (int k = 0; k < p_factor; ++k) {
			s += p_in[i * (size_t)p_factor + (size_t)k];
		}
		out[i] = s / (float)p_factor;
	}
	return out;
}

double difference(const std::vector<float> &x, int64_t p_begin, int p_len, int p_lag) {
	double s = 0.0;
	for (int k = 0; k < p_len; ++k) {
		const float d = at(x, p_begin + k) - at(x, p_begin + k + p_lag);
		s += (double)d * d;
	}
	return s;
}

// p_center を中心にした周期（元のレートのサンプル数）。音程が無ければ 0
double find_period(const std::vector<float> &p_full, double p_rate, const std::vector<float> &p_small, int p_factor, int64_t p_center, std::vector<float> &r_d) {
	const double rate = p_rate / p_factor;
	const int win = (int)(WINDOW_SEC * rate);
	const int min_lag = std::max(2, (int)(rate / MAX_HZ));
	const int max_lag = (int)(rate / MIN_HZ) + 1;
	const int64_t begin = p_center / p_factor - (win + max_lag) / 2;
	if (begin < 0 || begin + win + max_lag >= (int64_t)p_small.size()) {
		return 0.0;
	}
	const float *x = p_small.data() + begin;
	r_d.assign((size_t)max_lag + 2, 1.0f);
	float sum = 0.0f;
	for (int lag = 1; lag <= max_lag; ++lag) {
		float d = 0.0f;
		for (int k = 0; k < win; ++k) {
			const float v = x[k] - x[k + lag];
			d += v * v;
		}
		sum += d;
		r_d[(size_t)lag] = sum > 1e-12f ? d * (float)lag / sum : 1.0f;
	}
	int best = 0;
	for (int lag = min_lag; lag < max_lag; ++lag) {
		if (r_d[(size_t)lag] < YIN_THRESHOLD) {
			while (lag + 1 < max_lag && r_d[(size_t)lag + 1] < r_d[(size_t)lag]) {
				++lag;
			}
			best = lag;
			break;
		}
	}
	if (best == 0) {
		best = (int)(std::min_element(r_d.begin() + min_lag, r_d.begin() + max_lag) - r_d.begin());
		if (r_d[(size_t)best] > YIN_LIMIT) {
			return 0.0;
		}
	}
	// 元のレートで、周期を細かく求め直す
	const int len = (int)(WINDOW_SEC * p_rate);
	const int coarse = best * p_factor;
	const int64_t from = p_center - (len + coarse) / 2;
	const int lo = std::max(2, coarse - p_factor - 1);
	const int hi = coarse + p_factor + 1;
	int arg = lo;
	double dmin = 1e30;
	std::vector<double> dv;
	for (int lag = lo - 1; lag <= hi + 1; ++lag) {
		const double d = difference(p_full, from, len, lag);
		dv.push_back(d);
		if (lag >= lo && lag <= hi && d < dmin) {
			dmin = d;
			arg = lag;
		}
	}
	const size_t i = (size_t)(arg - lo + 1);
	return (double)arg + parabolic(dv[i - 1], dv[i], dv[i + 1]);
}

// フレームの並びからサンプル位置の高さ（区間の中だけで補間）
double note_at(const PitchTrack &p_track, const std::vector<float> &p_notes, double p_pos) {
	const double f = p_pos / p_track.hop;
	const int64_t i = std::clamp<int64_t>((int64_t)std::floor(f), 0, (int64_t)p_notes.size() - 1);
	const int64_t j = std::min<int64_t>(i + 1, (int64_t)p_notes.size() - 1);
	const float a = p_notes[(size_t)i], b = p_notes[(size_t)j];
	if (a < 0.0f) {
		return b;
	}
	if (b < 0.0f) {
		return a;
	}
	return a + (b - a) * std::clamp(f - (double)i, 0.0, 1.0);
}

// 声の周期ごとに印を付ける: 波形の山から始め、前の周期と一番よく似た位置を次の印にする
void place_marks(const std::vector<float> &x, const PitchTrack &p_track, PitchTrack::Segment &r_seg) {
	const double rate = p_track.rate;
	double period = rate / note_to_hz(note_at(p_track, p_track.note, (double)r_seg.begin));
	int64_t first = r_seg.begin;
	float peak = 0.0f;
	for (int64_t i = r_seg.begin; i < r_seg.begin + (int64_t)period && i < r_seg.end; ++i) {
		if (std::abs(at(x, i)) > peak) {
			peak = std::abs(at(x, i));
			first = i;
		}
	}
	r_seg.marks.push_back((double)first);
	double mark = (double)first;
	std::vector<double> score;
	while (true) {
		period = rate / note_to_hz(note_at(p_track, p_track.note, mark));
		const int64_t guess = (int64_t)std::llround(mark + period);
		if (guess >= r_seg.end) {
			break;
		}
		const int range = std::max(2, (int)(period * 0.12));
		const int half = (int)(period * 0.5);
		const int64_t prev = (int64_t)std::llround(mark);
		score.assign((size_t)(range * 2 + 1), 0.0);
		int arg = 0;
		for (int o = -range; o <= range; ++o) {
			double dot = 0.0, ea = 1e-12, eb = 1e-12;
			for (int k = -half; k <= half; ++k) {
				const double a = at(x, prev + k), b = at(x, guess + o + k);
				dot += a * b;
				ea += a * a;
				eb += b * b;
			}
			// 検出した周期から離れるほど少し不利にする（別の山へ飛ばないように）
			const double away = (double)o / range;
			score[(size_t)(o + range)] = dot / std::sqrt(ea * eb) - 0.05 * away * away;
			if (score[(size_t)(o + range)] > score[(size_t)arg]) {
				arg = o + range;
			}
		}
		double next = (double)(guess + arg - range);
		if (arg > 0 && arg < range * 2) {
			next += parabolic(score[(size_t)arg - 1], score[(size_t)arg], score[(size_t)arg + 1]);
		}
		// prev は整数に丸めた位置なので、その端数を戻す
		mark = next + (mark - (double)prev);
		r_seg.marks.push_back(mark);
	}
}

} // namespace

PitchTrack analyze_pitch(const SampleData &p_src) {
	PitchTrack t;
	t.rate = p_src.rate;
	t.hop = std::max(1, (int)(p_src.rate * HOP_SEC));
	const std::vector<float> x = to_mono(p_src);
	const int64_t n = (int64_t)x.size();
	if (n == 0) {
		return t;
	}
	const int factor = std::max(1, (int)(p_src.rate / 11025.0 + 0.5));
	const std::vector<float> small = decimate(x, factor);

	// 音量が小さすぎる所は調べない（一番大きい所の -45dB 未満）
	const int64_t frames = n / t.hop + 1;
	std::vector<float> level((size_t)frames, 0.0f);
	float loudest = 0.0f;
	for (int64_t f = 0; f < frames; ++f) {
		double s = 0.0;
		for (int64_t i = (f - 2) * t.hop; i < (f + 2) * t.hop; ++i) {
			s += (double)at(x, i) * at(x, i);
		}
		level[(size_t)f] = (float)std::sqrt(s / (4.0 * t.hop));
		loudest = std::max(loudest, level[(size_t)f]);
	}
	const float gate = std::max(1e-5f, loudest * 0.0056f);

	std::vector<float> raw((size_t)frames, -1.0f);
	std::vector<float> d;
	for (int64_t f = 0; f < frames; ++f) {
		if (level[(size_t)f] < gate) {
			continue;
		}
		const double period = find_period(x, p_src.rate, small, factor, f * t.hop, d);
		if (period > 0.0) {
			raw[(size_t)f] = (float)hz_to_note(p_src.rate / period);
		}
	}
	// 一瞬だけ 1 オクターブ跳ぶ検出ミスを、前後 5 フレームの真ん中の値で直す
	t.note = raw;
	for (int64_t f = 0; f < frames; ++f) {
		if (raw[(size_t)f] < 0.0f) {
			continue;
		}
		std::vector<float> near;
		for (int64_t k = std::max<int64_t>(0, f - 2); k <= std::min(frames - 1, f + 2); ++k) {
			if (raw[(size_t)k] >= 0.0f) {
				near.push_back(raw[(size_t)k]);
			}
		}
		std::nth_element(near.begin(), near.begin() + (long)(near.size() / 2), near.end());
		const float med = near[near.size() / 2];
		if (std::abs(med - raw[(size_t)f]) > 2.0f) {
			t.note[(size_t)f] = med;
		}
	}
	// 音程の続く区間。20ms より短いものは子音などとみなして捨てる
	int64_t f = 0;
	while (f < frames) {
		if (t.note[(size_t)f] < 0.0f) {
			++f;
			continue;
		}
		int64_t e = f;
		while (e < frames && t.note[(size_t)e] >= 0.0f) {
			++e;
		}
		if (e - f >= 4) {
			PitchTrack::Segment seg;
			seg.begin = f * t.hop;
			seg.end = std::min(n, e * t.hop);
			place_marks(x, t, seg);
			if (seg.marks.size() >= 3) {
				t.segments.push_back(std::move(seg));
				f = e;
				continue;
			}
		}
		std::fill(t.note.begin() + (long)f, t.note.begin() + (long)e, -1.0f);
		f = e;
	}
	return t;
}

std::vector<float> tuned_notes(const PitchTrack &p_track, const TuneSettings &p_set) {
	std::vector<float> out(p_track.note.size(), -1.0f);
	if ((p_set.scale_mask & 0x0fff) == 0) {
		return p_track.note;
	}
	const double frame_ms = 1000.0 * p_track.hop / p_track.rate;
	const double coef = p_set.speed_ms <= 0.0 ? 1.0 : 1.0 - std::exp(-frame_ms / p_set.speed_ms);
	int target = -1;
	double corr = 0.0;
	for (size_t f = 0; f < out.size(); ++f) {
		const double m = p_track.note[f];
		if (m < 0.0) {
			target = -1;
			continue;
		}
		int nearest = -1;
		for (int k = (int)std::floor(m) - 12; k <= (int)std::ceil(m) + 12; ++k) {
			if (k >= 0 && (p_set.scale_mask >> (k % 12)) & 1 && (nearest < 0 || std::abs(k - m) < std::abs(nearest - m))) {
				nearest = k;
			}
		}
		const bool onset = target < 0;
		// 境目で 2 つの音を行ったり来たりしないよう、今の音より 0.2 半音以上近くなったら移る
		if (onset || std::abs(nearest - m) + 0.2 < std::abs(target - m)) {
			target = nearest;
		}
		const double want = target - m;
		corr = onset ? want : corr + (want - corr) * coef;
		out[f] = (float)(m + corr);
	}
	return out;
}

SamplePtr tune_pitch(const SampleData &p_src, const PitchTrack &p_track, const TuneSettings &p_set) {
	auto out = std::make_shared<SampleData>(p_src);
	const int64_t n = p_src.frames();
	const std::vector<float> notes = tuned_notes(p_track, p_set);
	const double edge = std::max(1.0, EDGE_SEC * p_track.rate);
	const float mix = std::clamp(p_set.mix, 0.0f, 1.0f);
	const int channels = p_src.right.empty() ? 1 : 2;
	std::vector<float> acc[2], weight;
	for (const PitchTrack::Segment &seg : p_track.segments) {
		const int64_t len = seg.end - seg.begin;
		for (int c = 0; c < channels; ++c) {
			acc[c].assign((size_t)len, 0.0f);
		}
		weight.assign((size_t)len, 0.0f);
		// 新しい間隔で、一番近い印のまわり 2 周期分を窓を掛けて足し合わせる
		size_t mi = 0;
		double ts = seg.marks.front();
		// 区間の頭（最初の印より前）も埋める
		while (ts > (double)seg.begin) {
			ts -= p_track.rate / note_to_hz(note_at(p_track, notes, ts));
		}
		while (ts < (double)seg.end + p_track.rate / MIN_HZ) {
			while (mi + 1 < seg.marks.size() && std::abs(seg.marks[mi + 1] - ts) <= std::abs(seg.marks[mi] - ts)) {
				++mi;
			}
			const double clamped = std::clamp(ts, (double)seg.begin, (double)seg.end - 1.0);
			const double src_period = p_track.rate / note_to_hz(note_at(p_track, p_track.note, seg.marks[mi]));
			const double shift = seg.marks[mi] - ts;
			const int64_t a = std::max(seg.begin, (int64_t)std::ceil(ts - src_period));
			const int64_t b = std::min(seg.end - 1, (int64_t)std::floor(ts + src_period));
			for (int64_t i = a; i <= b; ++i) {
				const float w = 0.5f + 0.5f * (float)std::cos(3.14159265358979 * ((double)i - ts) / src_period);
				const size_t k = (size_t)(i - seg.begin);
				acc[0][k] += w * read_cubic(p_src.left, (double)i + shift);
				if (channels == 2) {
					acc[1][k] += w * read_cubic(p_src.right, (double)i + shift);
				}
				weight[k] += w;
			}
			ts += p_track.rate / note_to_hz(note_at(p_track, notes, clamped));
		}
		for (int64_t i = 0; i < len; ++i) {
			const double to_edge = (double)std::min(i, len - 1 - i);
			// ファイルの端では元の音も途切れているので、フェードは区間の端だけで十分
			const float v = mix * (float)std::clamp(to_edge / edge, 0.0, 1.0);
			const float g = 1.0f / std::max(0.25f, weight[(size_t)i]);
			const int64_t at_i = seg.begin + i;
			if (at_i >= n) {
				break;
			}
			out->left[(size_t)at_i] += v * (acc[0][(size_t)i] * g - p_src.left[(size_t)at_i]);
			if (channels == 2) {
				out->right[(size_t)at_i] += v * (acc[1][(size_t)i] * g - p_src.right[(size_t)at_i]);
			}
		}
	}
	return out;
}

int guess_major_key(const PitchTrack &p_track) {
	double hist[12] = {};
	double total = 0.0;
	for (float m : p_track.note) {
		if (m >= 0.0f) {
			hist[((int)std::lround(m)) % 12] += 1.0;
			total += 1.0;
		}
	}
	if (total <= 0.0) {
		return -1;
	}
	// メジャーの 7 音にどれだけ収まるか。同じくらいなら主音・3 度・5 度が多いほうを選ぶ
	static const double PROFILE[12] = { 1.3, 0.0, 1.0, 0.0, 1.15, 1.0, 0.0, 1.2, 0.0, 1.0, 0.0, 0.95 };
	int best = 0;
	double best_score = -1.0;
	for (int key = 0; key < 12; ++key) {
		double s = 0.0;
		for (int i = 0; i < 12; ++i) {
			s += hist[(key + i) % 12] * PROFILE[i];
		}
		if (s > best_score) {
			best_score = s;
			best = key;
		}
	}
	return best;
}

} // namespace sfx
