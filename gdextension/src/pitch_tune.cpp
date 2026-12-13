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
constexpr float CLEAR_THRESHOLD = 0.08f;
constexpr float VOICE_RATIO = 0.5f; // 音程のある所がこれより少なければ、声ではないとみなす
constexpr float LOWEST_SUNG = 37.0f; // 歌の音として扱う一番低い高さ（約 69Hz）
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
double find_period(const std::vector<float> &p_full, double p_rate, const std::vector<float> &p_small, int p_factor, int64_t p_center, std::vector<float> &r_d, bool &r_clear) {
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
	r_clear = false; // はっきりした周期か（声はほぼ必ずそうなる。和音は、似た周期が見つかっても少しずれている）
	for (int lag = min_lag; lag < max_lag; ++lag) {
		if (r_d[(size_t)lag] < YIN_THRESHOLD) {
			while (lag + 1 < max_lag && r_d[(size_t)lag + 1] < r_d[(size_t)lag]) {
				++lag;
			}
			best = lag;
			r_clear = r_d[(size_t)lag] < CLEAR_THRESHOLD;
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
	t.frames = p_src.frames();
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
	std::vector<bool> clear((size_t)frames, false);
	bool clear_now = false;
	for (int64_t f = 0; f < frames; ++f) {
		if (level[(size_t)f] < gate) {
			continue;
		}
		const double period = find_period(x, p_src.rate, small, factor, f * t.hop, d, clear_now);
		clear[(size_t)f] = clear_now;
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
	double voiced = 0.0, total = 0.0;
	for (int64_t k = 0; k < frames; ++k) {
		total += level[(size_t)k];
		voiced += t.note[(size_t)k] >= 0.0f && clear[(size_t)k] ? level[(size_t)k] : 0.0f;
	}
	t.level = std::move(level);
	t.voiced = total > 0.0 ? (float)(voiced / total) : 0.0f;
	return t;
}

std::vector<VoiceNote> find_voice_notes(const PitchTrack &p_track) {
	struct Run {
		int64_t begin, end;
		float key;
	};
	constexpr float CHANGE_COST = 6.0f; // 音を移る重さ（半音 × フレーム）。ビブラートやしゃくりで切れないように
	constexpr int MIN_FRAMES = 12; // これより短い音は隣にまとめる（60ms）
	constexpr int MIN_SPLIT = 16; // くぼみで分けるとき、両側に要る長さ（80ms）
	const int64_t total = (int64_t)p_track.note.size();
	// 高さの真ん中の値。頭と終わりのしゃくり・落ちは除く
	auto center = [&](int64_t b, int64_t e) {
		const int64_t cut = (e - b) * 15 / 100;
		std::vector<float> v(p_track.note.begin() + (long)(b + cut), p_track.note.begin() + (long)(e - cut));
		std::nth_element(v.begin(), v.begin() + (long)(v.size() / 2), v.end());
		return v[v.size() / 2];
	};
	std::vector<Run> all;
	for (const PitchTrack::Segment &seg : p_track.segments) {
		const int64_t f0 = seg.begin / p_track.hop;
		const int64_t f1 = std::min(total, (seg.end + p_track.hop - 1) / p_track.hop);
		if (f1 - f0 < MIN_FRAMES - 2) {
			continue;
		}
		// 半音の半分きざみの「今の音」を、動きと外れ方の合計が一番小さくなるように選ぶ
		const auto mm = std::minmax_element(p_track.note.begin() + (long)f0, p_track.note.begin() + (long)f1);
		const float base = std::floor(*mm.first);
		const int states = (int)(std::ceil(*mm.second) - base) * 2 + 1;
		const size_t len = (size_t)(f1 - f0);
		std::vector<float> cost((size_t)states, 0.0f);
		std::vector<int> from(len * (size_t)states);
		for (size_t f = 0; f < len; ++f) {
			const int cheapest = (int)(std::min_element(cost.begin(), cost.end()) - cost.begin());
			const float jump = cost[(size_t)cheapest] + CHANGE_COST;
			for (int s = 0; s < states; ++s) {
				const bool move = f > 0 && jump < cost[(size_t)s];
				from[f * (size_t)states + (size_t)s] = move ? cheapest : s;
				cost[(size_t)s] = (move ? jump : cost[(size_t)s]) + std::min(2.0f, std::abs(p_track.note[(size_t)f0 + f] - (base + 0.5f * (float)s)));
			}
		}
		std::vector<Run> runs;
		int state = (int)(std::min_element(cost.begin(), cost.end()) - cost.begin());
		int64_t end = f1;
		for (size_t f = len; f-- > 0;) {
			const int prev = from[f * (size_t)states + (size_t)state];
			if (prev != state || f == 0) {
				runs.insert(runs.begin(), { f0 + (int64_t)f, end, 0.0f });
				end = f0 + (int64_t)f;
			}
			state = prev;
		}
		for (Run &r : runs) {
			r.key = center(r.begin, r.end);
		}
		// 短すぎる音・ほとんど同じ高さの隣どうしをまとめる（短いものから）
		while (runs.size() > 1) {
			size_t at_i = runs.size();
			size_t into = 0;
			int64_t shortest = MIN_FRAMES;
			for (size_t i = 0; i < runs.size(); ++i) {
				if (runs[i].end - runs[i].begin < shortest) {
					shortest = runs[i].end - runs[i].begin;
					at_i = i;
				}
			}
			if (at_i < runs.size()) {
				const bool left = at_i > 0 && (at_i + 1 == runs.size() || std::abs(runs[at_i - 1].key - runs[at_i].key) <= std::abs(runs[at_i + 1].key - runs[at_i].key));
				into = left ? at_i - 1 : at_i;
			} else {
				while (into + 1 < runs.size() && std::abs(runs[into].key - runs[into + 1].key) >= 0.7f) {
					++into;
				}
				if (into + 1 >= runs.size()) {
					break;
				}
			}
			runs[into].end = runs[into + 1].end;
			runs.erase(runs.begin() + (long)into + 1);
			runs[into].key = center(runs[into].begin, runs[into].end);
		}
		all.insert(all.end(), runs.begin(), runs.end());
	}
	// 検出がほんの一瞬途切れただけなら、つなぐ
	for (size_t i = 0; i + 1 < all.size();) {
		if (all[i + 1].begin - all[i].end <= 4 && all[i + 1].begin > all[i].end && std::abs(all[i].key - all[i + 1].key) < 0.7f) {
			all[i].end = all[i + 1].end;
			all.erase(all.begin() + (long)i + 1);
		} else {
			++i;
		}
	}
	// 同じ高さで言葉が変わる所: 音量が両側の半分より小さくくぼむ所で分ける
	for (size_t i = 0; i < all.size();) {
		const int64_t b = all[i].begin, e = all[i].end;
		std::vector<float> right((size_t)(e - b) + 1, 0.0f);
		for (int64_t f = e - 1; f >= b; --f) {
			right[(size_t)(f - b)] = std::max(right[(size_t)(f - b) + 1], p_track.level[(size_t)f]);
		}
		float left = 0.0f, deepest = 2.0f;
		int64_t cut = -1;
		for (int64_t f = b; f < e - MIN_SPLIT; ++f) {
			left = std::max(left, p_track.level[(size_t)f]);
			const float ratio = std::min(left, right[(size_t)(f - b)]) / std::max(1e-9f, p_track.level[(size_t)f]);
			if (f >= b + MIN_SPLIT && ratio > deepest) {
				deepest = ratio;
				cut = f;
			}
		}
		if (cut < 0) {
			++i;
			continue;
		}
		all.insert(all.begin() + (long)i + 1, { cut, e, 0.0f });
		all[i].end = cut;
	}
	const float loudest = p_track.level.empty() ? 0.0f : *std::max_element(p_track.level.begin(), p_track.level.end());
	std::vector<VoiceNote> out;
	const double frames = std::max(1.0, (double)p_track.frames);
	for (const Run &r : all) {
		// 途切れをつないだ音の中には音程の無いフレームが混ざるので、除いてから真ん中を取る
		std::vector<float> v;
		const int64_t cut = (r.end - r.begin) * 15 / 100;
		for (int64_t f = r.begin + cut; f < r.end - cut; ++f) {
			if (p_track.note[(size_t)f] >= 0.0f) {
				v.push_back(p_track.note[(size_t)f]);
			}
		}
		if (v.empty()) {
			continue;
		}
		std::nth_element(v.begin(), v.begin() + (long)(v.size() / 2), v.end());
		// 電源や空調の低いうなり・とても小さな音は、歌とみなさない
		const float peak = *std::max_element(p_track.level.begin() + (long)r.begin, p_track.level.begin() + (long)r.end);
		if (v[v.size() / 2] < LOWEST_SUNG || peak < loudest * 0.06f) {
			continue;
		}
		out.push_back({ (double)(r.begin * p_track.hop) / frames, std::min(1.0, (double)(r.end * p_track.hop) / frames), v[v.size() / 2] });
	}
	return out;
}

namespace {

// p_notes（フレームごとの高さ）を音階に補正する（音程の無い所は -1 のまま）
std::vector<float> tuned_notes(const PitchTrack &p_track, const std::vector<float> &p_notes, const TuneSettings &p_set) {
	std::vector<float> out(p_notes.size(), -1.0f);
	if ((p_set.scale_mask & 0x0fff) == 0) {
		return p_notes;
	}
	const double frame_ms = 1000.0 * p_track.hop / p_track.rate;
	const double coef = p_set.speed_ms <= 0.0 ? 1.0 : 1.0 - std::exp(-frame_ms / p_set.speed_ms);
	int target = -1;
	double corr = 0.0;
	for (size_t f = 0; f < out.size(); ++f) {
		const double m = p_notes[f];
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

// 1 音ずつの直しの高さをフレームごとの高さに足す。音の境目では 20ms ほどかけて移る
std::vector<float> shifted_notes(const PitchTrack &p_track, const std::vector<VoiceEdit> &p_edits) {
	std::vector<float> out = p_track.note;
	if (p_edits.empty()) {
		return out;
	}
	const int64_t frames = (int64_t)out.size();
	std::vector<double> sum((size_t)frames + 1, 0.0);
	size_t e = 0;
	for (int64_t f = 0; f < frames; ++f) {
		// 音と音の間は、近いほうの音に合わせる
		const double pos = (double)(f * p_track.hop) / std::max(1.0, (double)p_track.frames);
		while (e + 1 < p_edits.size() && pos >= 0.5 * (p_edits[e].end + p_edits[e + 1].start)) {
			++e;
		}
		sum[(size_t)f + 1] = sum[(size_t)f] + p_edits[e].shift;
	}
	for (int64_t f = 0; f < frames; ++f) {
		if (out[(size_t)f] >= 0.0f) {
			const int64_t a = std::max<int64_t>(0, f - 2), b = std::min(frames, f + 3);
			out[(size_t)f] += (float)((sum[(size_t)b] - sum[(size_t)a]) / (double)(b - a));
		}
	}
	return out;
}

// 元の位置と、出来上がりの位置の対応（サンプル単位の折れ線）
struct TimeMap {
	std::vector<double> src, out;

	TimeMap(int64_t p_frames, double p_stretch, const std::vector<VoiceEdit> &p_edits) {
		const double n = (double)p_frames;
		add(0.0, 0.0);
		for (const VoiceEdit &e : p_edits) {
			add(e.start * n, e.to_start * n * p_stretch);
			add(e.end * n, e.to_end * n * p_stretch);
		}
		const double total = std::max(1.0, n * p_stretch);
		while (src.size() > 1 && (src.back() > n - 1.0 || out.back() > total - 1.0)) {
			src.pop_back();
			out.pop_back();
		}
		src.push_back(n);
		out.push_back(total);
	}

	// 戻ったり重なったりする点は捨てる
	void add(double p_src, double p_out) {
		if (src.empty() || (p_src >= src.back() + 1.0 && p_out >= out.back() + 1.0)) {
			src.push_back(p_src);
			out.push_back(p_out);
		}
	}

	bool identity() const {
		for (size_t i = 0; i < src.size(); ++i) {
			if (std::abs(src[i] - out[i]) > 0.5) {
				return false;
			}
		}
		return true;
	}

	static double convert(const std::vector<double> &a, const std::vector<double> &b, double v) {
		const size_t i = (size_t)std::clamp<int64_t>(std::upper_bound(a.begin(), a.end(), v) - a.begin(), 1, (int64_t)a.size() - 1);
		return b[i - 1] + (v - a[i - 1]) * (b[i] - b[i - 1]) / (a[i] - a[i - 1]);
	}
	double to_out(double v) const { return convert(src, out, v); }
	double to_src(double v) const { return convert(out, src, v); }
	int64_t length() const { return std::max<int64_t>(1, (int64_t)std::llround(out.back())); }
};

// 高さを変えずに長さを変える（WSOLA）。前の断片の続きに一番よく似た所を少し前後に探して、つないでいく。
// p_voice を渡すと、その中の音程のある区間は後で声の並べ直しで上書きするものとして、計算を飛ばす
std::shared_ptr<SampleData> stretch_wsola(const SampleData &p_src, const TimeMap &p_map, const PitchTrack *p_voice = nullptr) {
	auto out = std::make_shared<SampleData>(p_src);
	const int64_t n = p_src.frames();
	if (n == 0 || p_map.identity()) {
		return out;
	}
	const int64_t len = p_map.length();
	const bool stereo = !p_src.right.empty();
	out->left.assign((size_t)len, 0.0f);
	out->right.assign(stereo ? (size_t)len : 0, 0.0f);
	const std::vector<float> mono = to_mono(p_src);
	const int hop = std::max(16, (int)(p_src.rate * 0.0125));
	const int range = std::max(8, (int)(p_src.rate * 0.01));
	std::vector<float> win((size_t)hop * 2);
	for (int i = 0; i < hop * 2; ++i) {
		win[(size_t)i] = 0.5f - 0.5f * (float)std::cos(3.14159265358979 * ((double)i + 0.5) / hop);
	}
	// p_want から始まる音と p_cand から始まる音の似ている度合い（p_step 個おきに見る）
	auto similarity = [&](int64_t p_want, int64_t p_cand, int p_step) {
		double dot = 0.0, ea = 1e-9, eb = 1e-9;
		for (int k = 0; k < hop * 2; k += p_step) {
			const double a = at(mono, p_want + k), b = at(mono, p_cand + k);
			dot += a * b;
			ea += a * a;
			eb += b * b;
		}
		return dot / std::sqrt(ea * eb);
	};
	int64_t prev = 0;
	bool first = true;
	size_t seg = 0;
	const double keep = EDGE_SEC * p_src.rate + 2.0; // 区間の端のクロスフェードには要る
	// 断片の真ん中が k * hop に来る（最初の断片は半分が頭より前）
	for (int64_t center = 0; center - hop < len; center += hop) {
		if (p_voice) {
			while (seg < p_voice->segments.size() && p_map.to_out((double)p_voice->segments[seg].end) - keep < (double)(center + hop)) {
				++seg;
			}
			if (seg < p_voice->segments.size() && p_map.to_out((double)p_voice->segments[seg].begin) + keep <= (double)(center - hop)) {
				first = true;
				continue;
			}
		}
		const int64_t nominal = (int64_t)std::llround(p_map.to_src((double)center)) - hop;
		int64_t from = nominal;
		if (!first && prev + hop != nominal) {
			const int64_t want = prev + hop;
			const int coarse = 4;
			double best = -2.0;
			// 終わり近くでは後ろを探さない（音の無い所を読んで、最後が欠けてしまう）
			const int limit = nominal + hop * 2 + range > n ? 0 : range;
			for (int o = -range; o <= limit; o += coarse) {
				const double s = similarity(want, nominal + o, coarse) - 0.02 * std::abs(o) / range;
				if (s > best) {
					best = s;
					from = nominal + o;
				}
			}
			best = -2.0;
			const int64_t mid = from;
			for (int o = -coarse + 1; o < coarse && mid + o <= nominal + limit; ++o) {
				const double s = similarity(want, mid + o, 2);
				if (s > best) {
					best = s;
					from = mid + o;
				}
			}
		}
		first = false;
		for (int k = 0; k < hop * 2; ++k) {
			const int64_t i = center - hop + k;
			if (i < 0 || i >= len) {
				continue;
			}
			out->left[(size_t)i] += win[(size_t)k] * at(p_src.left, from + k);
			if (stereo) {
				out->right[(size_t)i] += win[(size_t)k] * at(p_src.right, from + k);
			}
		}
		prev = from;
	}
	return out;
}

// 読む速さを変えて p_frames の長さにする（高さも変わる）
SamplePtr resample_to(const SampleData &p_src, int64_t p_frames, double p_speed) {
	auto out = std::make_shared<SampleData>(p_src);
	out->left.resize((size_t)p_frames);
	if (!p_src.right.empty()) {
		out->right.resize((size_t)p_frames);
	}
	for (int64_t i = 0; i < p_frames; ++i) {
		out->left[(size_t)i] = read_cubic(p_src.left, (double)i * p_speed);
		if (!p_src.right.empty()) {
			out->right[(size_t)i] = read_cubic(p_src.right, (double)i * p_speed);
		}
	}
	return out;
}

// 声を p_notes の高さ・p_map の長さで並べ直す。p_base は音程の無い所に使う音（長さは合わせてあるもの）
std::shared_ptr<SampleData> render_voice(const SampleData &p_src, const PitchTrack &p_track, const std::vector<float> &p_notes, const TimeMap &p_map, const SampleData &p_base) {
	auto out = std::make_shared<SampleData>(p_base);
	const int64_t n = p_base.frames();
	const double edge = std::max(1.0, EDGE_SEC * p_track.rate);
	const int channels = p_src.right.empty() ? 1 : 2;
	std::vector<float> acc[2], weight;
	for (const PitchTrack::Segment &seg : p_track.segments) {
		// 出来上がりの中での区間
		const int64_t begin = (int64_t)std::llround(p_map.to_out((double)seg.begin));
		const int64_t end = (int64_t)std::llround(p_map.to_out((double)seg.end));
		const int64_t len = end - begin;
		for (int c = 0; c < channels; ++c) {
			acc[c].assign((size_t)len, 0.0f);
		}
		weight.assign((size_t)len, 0.0f);
		// 新しい間隔で、一番近い印のまわり 2 周期分を窓を掛けて足し合わせる（伸ばすときは同じ周期を繰り返し使う）
		size_t mi = 0;
		double ts = p_map.to_out(seg.marks.front());
		// 区間の頭（最初の印より前）も埋める
		while (ts > (double)begin) {
			ts -= p_track.rate / note_to_hz(note_at(p_track, p_notes, p_map.to_src(ts)));
		}
		while (ts < (double)end + p_track.rate / MIN_HZ) {
			const double want = p_map.to_src(ts); // 元の音での位置
			while (mi + 1 < seg.marks.size() && std::abs(seg.marks[mi + 1] - want) <= std::abs(seg.marks[mi] - want)) {
				++mi;
			}
			const double clamped = std::clamp(want, (double)seg.begin, (double)seg.end - 1.0);
			const double src_period = p_track.rate / note_to_hz(note_at(p_track, p_track.note, seg.marks[mi]));
			const double shift = seg.marks[mi] - ts;
			const int64_t a = std::max(begin, (int64_t)std::ceil(ts - src_period));
			const int64_t b = std::min(end - 1, (int64_t)std::floor(ts + src_period));
			for (int64_t i = a; i <= b; ++i) {
				const float w = 0.5f + 0.5f * (float)std::cos(3.14159265358979 * ((double)i - ts) / src_period);
				const size_t k = (size_t)(i - begin);
				acc[0][k] += w * read_cubic(p_src.left, (double)i + shift);
				if (channels == 2) {
					acc[1][k] += w * read_cubic(p_src.right, (double)i + shift);
				}
				weight[k] += w;
			}
			ts += p_track.rate / note_to_hz(note_at(p_track, p_notes, clamped));
		}
		for (int64_t i = 0; i < len; ++i) {
			const double to_edge = (double)std::min(i, len - 1 - i);
			// ファイルの端では元の音も途切れているので、フェードは区間の端だけで十分
			const float v = (float)std::clamp(to_edge / edge, 0.0, 1.0);
			const float g = 1.0f / std::max(0.25f, weight[(size_t)i]);
			const int64_t at_i = begin + i;
			if (at_i >= n) {
				break;
			}
			out->left[(size_t)at_i] += v * (acc[0][(size_t)i] * g - p_base.left[(size_t)at_i]);
			if (channels == 2) {
				out->right[(size_t)at_i] += v * (acc[1][(size_t)i] * g - p_base.right[(size_t)at_i]);
			}
		}
	}
	return out;
}

std::vector<float> transposed(std::vector<float> p_notes, double p_semitones) {
	for (float &m : p_notes) {
		if (m >= 0.0f) {
			m += (float)p_semitones;
		}
	}
	return p_notes;
}

} // namespace

SamplePtr tune_pitch(const SampleData &p_src, const PitchTrack &p_track, const TuneSettings &p_set) {
	const double stretch = std::clamp(p_set.stretch, 0.1, 10.0);
	const bool warp = p_set.semitones != 0.0 || stretch != 1.0 || !p_set.notes.empty();
	if (warp && p_set.notes.empty() && p_track.voiced < VOICE_RATIO) {
		// 声ではない: 補正があれば掛けてから、全体をまとめて変える
		TuneSettings only_tune = p_set;
		only_tune.semitones = 0.0;
		only_tune.stretch = 1.0;
		const SamplePtr tuned = tune_pitch(p_src, p_track, only_tune);
		const double speed = std::pow(2.0, p_set.semitones / 12.0);
		const auto longer = stretch_wsola(*tuned, TimeMap(tuned->frames(), stretch * speed, {}));
		return resample_to(*longer, std::max<int64_t>(1, (int64_t)std::llround((double)p_src.frames() * stretch)), speed);
	}
	const TimeMap map(p_src.frames(), stretch, p_set.notes);
	const auto base = stretch_wsola(p_src, map, &p_track);
	const bool correct = (p_set.scale_mask & 0x0fff) != 0;
	const float mix = correct ? std::clamp(p_set.mix, 0.0f, 1.0f) : 1.0f;
	const std::vector<float> sung = shifted_notes(p_track, p_set.notes);
	auto out = render_voice(p_src, p_track, transposed(tuned_notes(p_track, sung, p_set), p_set.semitones), map, *base);
	if (mix < 1.0f) {
		// 補正していない声（ピッチと長さは同じだけ変える）を混ぜる
		const auto dry = warp ? render_voice(p_src, p_track, transposed(sung, p_set.semitones), map, *base) : base;
		for (size_t i = 0; i < out->left.size(); ++i) {
			out->left[i] = dry->left[i] + mix * (out->left[i] - dry->left[i]);
		}
		for (size_t i = 0; i < out->right.size(); ++i) {
			out->right[i] = dry->right[i] + mix * (out->right[i] - dry->right[i]);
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
